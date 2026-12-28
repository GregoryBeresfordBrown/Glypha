// The Metal backend: GL::Renderer and the drawing half of GL::Image, for Apple
// platforms. It stands in for GLRenderer.cpp and the OpenGL part of GLImage.cpp.
//
// The game draws a few hundred small shapes a frame, in order, back to front.
// Each one is appended to a per-frame vertex buffer and drawn at once, so the
// order the game asks for is the order on screen.
//
// A frame takes two passes, so that the game can fill a window of any size
// and its pixels still look square. First the game is drawn into a canvas
// that is a whole multiple of its own size, with no smoothing. Then the
// canvas is drawn into the window, smoothed over the last fraction of a pixel.

#include "GLRenderer.h"
#include "GLImage.h"
#include "GLMetal.h"
#include <cmath>
#include <cstring>
#include <vector>

#if !__has_feature(objc_arc)
#error "GLRendererMetal.mm must be compiled with -fobjc-arc"
#endif

namespace {

// How the fragment shader colours a shape.
const float kSolid = 0.0f;    // the fill colour
const float kTexture = 1.0f;  // the image as it is
const float kTint = 2.0f;     // the image as a stencil for the fill colour

struct Vertex {
    float x, y;        // game pixels, origin top left
    float u, v;        // texture coordinates, 0..1
    float r, g, b, a;  // fill colour
    float mode;
};

const NSUInteger kMaxVertices = 32768;  // per frame; a busy frame uses about 3000
const int kBuffers = 3;                 // frames that may be in flight at once
const size_t kMaxPolygon = 16;
const double kMaxCanvasScale = 8.0;     // 5120 x 3680 for a 640 x 460 game

NSString *const kShaderSource = @R"MSL(
#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float2 position [[attribute(0)]];
    float2 uv       [[attribute(1)]];
    float4 color    [[attribute(2)]];
    float  mode     [[attribute(3)]];
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float  mode;
};

vertex VertexOut glyphaVertex(VertexIn in [[stage_in]], constant float2 &size [[buffer(1)]])
{
    VertexOut out;
    out.position = float4(in.position.x / size.x * 2.0 - 1.0, 1.0 - in.position.y / size.y * 2.0, 0.0, 1.0);
    out.uv = in.uv;
    out.color = in.color;
    out.mode = in.mode;
    return out;
}

fragment float4 glyphaFragment(VertexOut in [[stage_in]], texture2d<float> image [[texture(0)]], sampler nearest [[sampler(0)]])
{
    if (in.mode < 0.5) {
        return in.color;
    }
    float4 texel = image.sample(nearest, in.uv);
    if (in.mode < 1.5) {
        return texel;
    }
    // What OpenGL's GL_BLEND texture mode did with its default, black,
    // environment colour. The font is drawn this way.
    return float4(in.color.rgb * (1.0 - texel.rgb), in.color.a * texel.a);
}
)MSL";

struct Backend {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> library;
    id<MTLRenderPipelineState> pipeline;
    MTLPixelFormat pipelineFormat;
    id<MTLSamplerState> nearest;   // for the game's own art
    id<MTLSamplerState> smooth;    // for the canvas on its way to the window
    id<MTLTexture> canvas;
    id<MTLBuffer> buffers[kBuffers];
    dispatch_semaphore_t inFlight;
    std::vector<id<MTLTexture>> textures;  // GL::Image's texture_ indexes this; 0 is a blank stand-in

    // The frame being drawn.
    id<MTLCommandBuffer> commandBuffer;
    id<MTLRenderCommandEncoder> encoder;
    id<MTLBuffer> buffer;
    MTKView *view;
    CGRect target;
    Vertex *vertices;
    NSUInteger used;
    int frame;
    id<MTLTexture> bound;  // the texture the encoder has now

    float size[2];   // the game's own coordinate space
    float color[4];  // the fill colour
    float lineWidth;

    Backend();
    void makePipeline(MTLPixelFormat format);
    void makeCanvas(NSUInteger width, NSUInteger height, MTLPixelFormat format);
    void beginPass(MTLRenderPassDescriptor *pass, MTLViewport viewport, id<MTLSamplerState> sampler);
    GLuint addTexture(const void *bgra, int width, int height);
    id<MTLTexture> texture(GLuint index) const;
    Vertex vertex(float x, float y, float u, float v, float mode) const;
    void fan(const Vertex *points, size_t count, id<MTLTexture> texture);
};

Backend& backend()
{
    static Backend instance;
    return instance;
}

Backend::Backend()
    : pipelineFormat(MTLPixelFormatInvalid)
    , vertices(nullptr)
    , used(0)
    , frame(0)
    , size{640.0f, 460.0f}
    , color{1.0f, 1.0f, 1.0f, 1.0f}
    , lineWidth(1.0f)
{
    device = MTLCreateSystemDefaultDevice();
    queue = [device newCommandQueue];
    inFlight = dispatch_semaphore_create(kBuffers);

    NSError *error = nil;
    library = [device newLibraryWithSource:kShaderSource options:nil error:&error];
    if (library == nil) {
        NSLog(@"Glypha: can't compile the shaders: %@", error);
    }

    MTLSamplerDescriptor *samplerDescriptor = [[MTLSamplerDescriptor alloc] init];
    samplerDescriptor.minFilter = MTLSamplerMinMagFilterNearest;
    samplerDescriptor.magFilter = MTLSamplerMinMagFilterNearest;
    nearest = [device newSamplerStateWithDescriptor:samplerDescriptor];
    samplerDescriptor.minFilter = MTLSamplerMinMagFilterLinear;
    samplerDescriptor.magFilter = MTLSamplerMinMagFilterLinear;
    smooth = [device newSamplerStateWithDescriptor:samplerDescriptor];

    for (int i = 0; i < kBuffers; ++i) {
        buffers[i] = [device newBufferWithLength:kMaxVertices * sizeof(Vertex) options:MTLResourceStorageModeShared];
    }

    const unsigned char white[4] = {255, 255, 255, 255};
    addTexture(white, 1, 1);
}

void Backend::makePipeline(MTLPixelFormat format)
{
    MTLVertexDescriptor *layout = [[MTLVertexDescriptor alloc] init];
    layout.attributes[0].format = MTLVertexFormatFloat2;
    layout.attributes[0].offset = offsetof(Vertex, x);
    layout.attributes[1].format = MTLVertexFormatFloat2;
    layout.attributes[1].offset = offsetof(Vertex, u);
    layout.attributes[2].format = MTLVertexFormatFloat4;
    layout.attributes[2].offset = offsetof(Vertex, r);
    layout.attributes[3].format = MTLVertexFormatFloat;
    layout.attributes[3].offset = offsetof(Vertex, mode);
    layout.layouts[0].stride = sizeof(Vertex);

    MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
    descriptor.vertexFunction = [library newFunctionWithName:@"glyphaVertex"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"glyphaFragment"];
    descriptor.vertexDescriptor = layout;
    MTLRenderPipelineColorAttachmentDescriptor *target = descriptor.colorAttachments[0];
    target.pixelFormat = format;
    target.blendingEnabled = YES;
    target.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    target.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    target.sourceAlphaBlendFactor = MTLBlendFactorOne;
    target.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;

    NSError *error = nil;
    pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    pipelineFormat = format;
    if (pipeline == nil) {
        NSLog(@"Glypha: can't build the render pipeline: %@", error);
    }
}

void Backend::makeCanvas(NSUInteger width, NSUInteger height, MTLPixelFormat format)
{
    if (canvas != nil && canvas.width == width && canvas.height == height && canvas.pixelFormat == format) {
        return;
    }
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModePrivate;
    canvas = [device newTextureWithDescriptor:descriptor];
}

void Backend::beginPass(MTLRenderPassDescriptor *pass, MTLViewport viewport, id<MTLSamplerState> sampler)
{
    encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
    [encoder setViewport:viewport];
    [encoder setRenderPipelineState:pipeline];
    [encoder setVertexBuffer:buffer offset:0 atIndex:0];
    [encoder setVertexBytes:size length:sizeof(size) atIndex:1];
    [encoder setFragmentSamplerState:sampler atIndex:0];
    [encoder setFragmentTexture:textures[0] atIndex:0];
    bound = textures[0];
}

GLuint Backend::addTexture(const void *bgra, int width, int height)
{
    const NSUInteger w = static_cast<NSUInteger>(width);
    const NSUInteger h = static_cast<NSUInteger>(height);
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    [texture replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:bgra bytesPerRow:w * 4];
    textures.push_back(texture);
    return static_cast<GLuint>(textures.size() - 1);
}

id<MTLTexture> Backend::texture(GLuint index) const
{
    return index < textures.size() ? textures[index] : nil;
}

Vertex Backend::vertex(float x, float y, float u, float v, float mode) const
{
    const Vertex result = {x, y, u, v, color[0], color[1], color[2], color[3], mode};
    return result;
}

// Draws a convex polygon given as a fan around its first point.
void Backend::fan(const Vertex *points, size_t count, id<MTLTexture> texture)
{
    const NSUInteger needed = (count - 2) * 3;
    if (encoder == nil || texture == nil || count < 3 || count > kMaxPolygon || used + needed > kMaxVertices) {
        return;
    }
    Vertex *out = vertices + used;
    for (size_t i = 1; i + 1 < count; ++i) {
        *out++ = points[0];
        *out++ = points[i];
        *out++ = points[i + 1];
    }
    if (texture != bound) {
        [encoder setFragmentTexture:texture atIndex:0];
        bound = texture;
    }
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:used vertexCount:needed];
    used += needed;
}

}

#pragma mark - What the front end calls

id<MTLDevice> GL::Metal::device()
{
    return backend().device;
}

CGRect GL::Metal::fitRect(CGSize drawablePixels, int gameWidth, int gameHeight)
{
    const double scale = MIN(drawablePixels.width / gameWidth, drawablePixels.height / gameHeight);
    const double width = floor(gameWidth * scale);
    const double height = floor(gameHeight * scale);
    return CGRectMake(floor((drawablePixels.width - width) / 2.0), floor((drawablePixels.height - height) / 2.0), width, height);
}

bool GL::Metal::beginFrame(MTKView *view, CGRect target)
{
    Backend& b = backend();
    if (view.currentDrawable == nil || b.library == nil || target.size.width < 1.0 || target.size.height < 1.0) {
        return false;
    }
    if (b.pipeline == nil || b.pipelineFormat != view.colorPixelFormat) {
        b.makePipeline(view.colorPixelFormat);
        if (b.pipeline == nil) {
            return false;
        }
    }

    // The canvas: the next whole multiple of the game's size at or above the
    // size it will have in the window.
    const double scale = MIN(MAX(ceil(target.size.width / b.size[0]), 1.0), kMaxCanvasScale);
    const double width = b.size[0] * scale, height = b.size[1] * scale;
    b.makeCanvas(static_cast<NSUInteger>(width), static_cast<NSUInteger>(height), view.colorPixelFormat);

    // Never write into a vertex buffer the GPU may still be reading.
    dispatch_semaphore_wait(b.inFlight, DISPATCH_TIME_FOREVER);
    b.frame = (b.frame + 1) % kBuffers;
    b.buffer = b.buffers[b.frame];
    b.vertices = static_cast<Vertex *>(b.buffer.contents);
    b.used = 0;
    b.view = view;
    b.target = target;
    b.commandBuffer = [b.queue commandBuffer];

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = b.canvas;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    const MTLViewport whole = {0.0, 0.0, width, height, 0.0, 1.0};
    b.beginPass(pass, whole, b.nearest);
    return true;
}

void GL::Metal::endFrame()
{
    Backend& b = backend();
    [b.encoder endEncoding];
    b.encoder = nil;

    // The canvas goes to the window as one rectangle the size of the game.
    MTLRenderPassDescriptor *pass = b.view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = b.view.currentDrawable;
    if (pass != nil && drawable != nil) {
        const MTLViewport viewport = {b.target.origin.x, b.target.origin.y, b.target.size.width, b.target.size.height, 0.0, 1.0};
        b.beginPass(pass, viewport, b.smooth);
        const Vertex corners[4] = {
            b.vertex(0.0f, 0.0f, 0.0f, 0.0f, kTexture),
            b.vertex(0.0f, b.size[1], 0.0f, 1.0f, kTexture),
            b.vertex(b.size[0], b.size[1], 1.0f, 1.0f, kTexture),
            b.vertex(b.size[0], 0.0f, 1.0f, 0.0f, kTexture),
        };
        b.fan(corners, 4, b.canvas);
        [b.encoder endEncoding];
        [b.commandBuffer presentDrawable:drawable];
    }

    dispatch_semaphore_t inFlight = b.inFlight;
    [b.commandBuffer addCompletedHandler:^(id<MTLCommandBuffer> __unused finished) {
        dispatch_semaphore_signal(inFlight);
    }];
    [b.commandBuffer commit];
    b.encoder = nil;
    b.commandBuffer = nil;
    b.buffer = nil;
    b.bound = nil;
    b.view = nil;
    b.vertices = nullptr;
}

#pragma mark - GL::Renderer

void GL::Renderer::resize(int width, int height)
{
    bounds_.setSize(width, height);
    Backend& b = backend();
    b.size[0] = static_cast<float>(width);
    b.size[1] = static_cast<float>(height);
}

void GL::Renderer::clear()
{
    // The render pass clears the drawable when the frame begins.
}

void GL::Renderer::fillRect(const GL::Rect& rect)
{
    Backend& b = backend();
    const float left = static_cast<float>(rect.left), top = static_cast<float>(rect.top);
    const float right = static_cast<float>(rect.right), bottom = static_cast<float>(rect.bottom);
    const Vertex corners[4] = {
        b.vertex(left, top, 0.0f, 0.0f, kSolid),
        b.vertex(left, bottom, 0.0f, 0.0f, kSolid),
        b.vertex(right, bottom, 0.0f, 0.0f, kSolid),
        b.vertex(right, top, 0.0f, 0.0f, kSolid),
    };
    b.fan(corners, 4, b.texture(0));
}

void GL::Renderer::setFillColor(float red, float green, float blue)
{
    Backend& b = backend();
    b.color[0] = red;
    b.color[1] = green;
    b.color[2] = blue;
    b.color[3] = 1.0f;
}

GL::Rect GL::Renderer::bounds()
{
    return bounds_;
}

void GL::Renderer::beginLines(float lineWidth, bool)
{
    backend().lineWidth = lineWidth;
}

void GL::Renderer::endLines()
{
}

void GL::Renderer::moveTo(int h, int v)
{
    lineStart_.h = h;
    lineStart_.v = v;
}

// Metal has no wide lines, so a line is a thin rectangle along it.
void GL::Renderer::lineTo(int h, int v)
{
    Backend& b = backend();
    const float x0 = static_cast<float>(lineStart_.h), y0 = static_cast<float>(lineStart_.v);
    const float x1 = static_cast<float>(h), y1 = static_cast<float>(v);
    const float dx = x1 - x0, dy = y1 - y0;
    const float length = std::sqrt(dx * dx + dy * dy);
    if (length <= 0.0f) {
        return;
    }
    const float nx = -dy / length * b.lineWidth * 0.5f;
    const float ny = dx / length * b.lineWidth * 0.5f;
    const Vertex corners[4] = {
        b.vertex(x0 + nx, y0 + ny, 0.0f, 0.0f, kSolid),
        b.vertex(x0 - nx, y0 - ny, 0.0f, 0.0f, kSolid),
        b.vertex(x1 - nx, y1 - ny, 0.0f, 0.0f, kSolid),
        b.vertex(x1 + nx, y1 + ny, 0.0f, 0.0f, kSolid),
    };
    b.fan(corners, 4, b.texture(0));
}

#pragma mark - GL::Image

void GL::Image::loadTextureData_(const void *texData, bool hasAlpha)
{
    loadTextureData_(texData, 0, hasAlpha);
}

// `texData` is width_ x height_ BGRA pixels, top row first.
void GL::Image::loadTextureData_(const void *texData, GLenum, bool hasAlpha)
{
    alpha_ = hasAlpha;
    texture_ = backend().addTexture(texData, width_, height_);
}

void GL::Image::draw(const GL::Point *dest, size_t numDest, const GL::Point *src, size_t numSrc) const
{
    if (numDest != numSrc || numDest < 3 || numDest > kMaxPolygon) {
        return;
    }
    Backend& b = backend();
    const float mode = colorBlending_ ? kTint : kTexture;
    const float width = static_cast<float>(width_), height = static_cast<float>(height_);
    Vertex points[kMaxPolygon];
    for (size_t i = 0; i < numDest; ++i) {
        points[i] = b.vertex(static_cast<float>(dest[i].h), static_cast<float>(dest[i].v),
                             static_cast<float>(src[i].h) / width, static_cast<float>(src[i].v) / height, mode);
    }
    b.fan(points, numDest, b.texture(texture_));
}
