#ifndef GLMETAL_H
#define GLMETAL_H

// What a front end on an Apple platform needs to point the game's drawing at
// one of its views. Objective-C++ only.

#import <MetalKit/MetalKit.h>

namespace GL {
namespace Metal {

// The device every texture and buffer is made on. The view must use it too.
id<MTLDevice> device();

// Where the game goes in a drawable of the given size, in drawable pixels:
// as large as fits with its shape kept, centred.
CGRect fitRect(CGSize drawablePixels, int gameWidth, int gameHeight);

// Everything the game draws between beginFrame and endFrame ends up in the
// view's drawable, inside `target` (in drawable pixels, origin top left).
// beginFrame returns false when there is nothing to draw into; endFrame must
// then be skipped.
bool beginFrame(MTKView *view, CGRect target);
void endFrame();

}
}

#endif
