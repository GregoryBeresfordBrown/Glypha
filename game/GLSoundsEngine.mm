// The game's sounds on Apple platforms, through one AVAudioEngine.
//
// Each sound is decoded once into memory. A sound that starts takes a free
// voice, so any of them can overlap, themselves included. One more voice is
// for a sound that is held: it loops until it is let go. The mix then gets a
// little echo (the game is set in a stone temple) and passes a limiter, so a
// pile-up of loud sounds is turned down instead of clipped.

#include "GLSounds.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include <cstring>
#include <mutex>

#if !__has_feature(objc_arc)
#error "GLSoundsEngine.mm must be compiled with -fobjc-arc"
#endif

namespace {

const int kVoices = 16;
const float kEchoPercent = 12.0f;
// A voice in the middle comes out 3 dB down in each speaker, and the sound
// files leave 3 dB of room below full scale (tools/remaster-sounds.py). The
// limiter gives both back, and holds the peaks that then go over.
const float kLimiterPreGainDecibels = 6.0f;

unsigned Read16(const unsigned char *p)
{
    return static_cast<unsigned>(p[0]) | static_cast<unsigned>(p[1]) << 8;
}

unsigned Read32(const unsigned char *p)
{
    return Read16(p) | Read16(p + 2) << 16;
}

// A RIFF/WAVE file of 8 or 16-bit PCM, as mono float samples.
AVAudioPCMBuffer *Decode(const unsigned char *bytes, unsigned length)
{
    if (length < 12 || memcmp(bytes, "RIFF", 4) != 0 || memcmp(bytes + 8, "WAVE", 4) != 0) {
        return nil;
    }
    unsigned encoding = 0, channels = 0, rate = 0, bits = 0, dataLength = 0;
    const unsigned char *data = nullptr;
    for (unsigned at = 12; at + 8 <= length; ) {
        const unsigned char *chunk = bytes + at;
        const unsigned size = Read32(chunk + 4);
        if (size > length - at - 8) {
            break;
        }
        if (memcmp(chunk, "fmt ", 4) == 0 && size >= 16) {
            encoding = Read16(chunk + 8);
            channels = Read16(chunk + 10);
            rate = Read32(chunk + 12);
            bits = Read16(chunk + 22);
        } else if (memcmp(chunk, "data", 4) == 0) {
            data = chunk + 8;
            dataLength = size;
        }
        at += 8 + size + (size & 1);  // chunks start on even bytes
    }
    const bool pcm = encoding == 1 && (bits == 8 || bits == 16);
    if (!pcm || channels == 0 || rate == 0 || data == nullptr) {
        return nil;
    }
    const unsigned sampleBytes = bits / 8;
    const unsigned frames = dataLength / (channels * sampleBytes);
    if (frames == 0) {
        return nil;
    }

    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:1];
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
    buffer.frameLength = frames;
    float *out = buffer.floatChannelData[0];
    for (unsigned frame = 0; frame < frames; ++frame) {
        float sum = 0.0f;
        for (unsigned channel = 0; channel < channels; ++channel) {
            const unsigned char *sample = data + (frame * channels + channel) * sampleBytes;
            if (bits == 8) {
                sum += (static_cast<float>(sample[0]) - 128.0f) / 128.0f;  // unsigned
            } else {
                sum += static_cast<float>(static_cast<int16_t>(Read16(sample))) / 32768.0f;
            }
        }
        out[frame] = sum / static_cast<float>(channels);
    }
    return buffer;
}

class Engine {
public:
    void load(int which, const unsigned char *bytes, unsigned length);
    void play(int which, float volume);
    void hold(int which, float volume);

private:
    void build(AVAudioFormat *format);
    bool running();

    std::mutex mutex_;
    AVAudioEngine *engine_;
    AVAudioFormat *format_;                 // of every sound: the first one's
    AVAudioPCMBuffer *sounds_[kMaxSounds];
    AVAudioPlayerNode *voices_[kVoices];
    NSTimeInterval busyUntil_[kVoices];     // when each voice's sound ends
    AVAudioPlayerNode *held_;               // the voice of the sound that is held
    int heldSound_;                         // which sound that is, or -1
};

// voices -> mix -> echo -> limiter -> the engine's own mixer -> the speakers
void Engine::build(AVAudioFormat *format)
{
    format_ = format;
    engine_ = [[AVAudioEngine alloc] init];
    AVAudioFormat *stereo = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:format.sampleRate channels:2];

    AVAudioMixerNode *mix = [[AVAudioMixerNode alloc] init];
    AVAudioUnitReverb *echo = [[AVAudioUnitReverb alloc] init];
    [echo loadFactoryPreset:AVAudioUnitReverbPresetMediumChamber];
    echo.wetDryMix = kEchoPercent;
    const AudioComponentDescription peakLimiter = {kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter, kAudioUnitManufacturer_Apple, 0, 0};
    AVAudioUnitEffect *limiter = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:peakLimiter];

    [engine_ attachNode:mix];
    [engine_ attachNode:echo];
    [engine_ attachNode:limiter];
    for (int i = 0; i < kVoices; ++i) {
        voices_[i] = [[AVAudioPlayerNode alloc] init];
        busyUntil_[i] = 0.0;
        [engine_ attachNode:voices_[i]];
        [engine_ connect:voices_[i] to:mix format:format];
    }
    held_ = [[AVAudioPlayerNode alloc] init];
    heldSound_ = -1;
    [engine_ attachNode:held_];
    [engine_ connect:held_ to:mix format:format];
    [engine_ connect:mix to:echo format:stereo];
    [engine_ connect:echo to:limiter format:stereo];
    [engine_ connect:limiter to:engine_.mainMixerNode format:stereo];
    AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, kLimiterPreGainDecibels, 0);
}

void Engine::load(int which, const unsigned char *bytes, unsigned length)
{
    std::lock_guard<std::mutex> lock(mutex_);
    AVAudioPCMBuffer *sound = Decode(bytes, length);
    if (sound == nil) {
        NSLog(@"Glypha: sound %d is not a PCM WAVE file", which);
        return;
    }
    if (engine_ == nil) {
        build(sound.format);
    }
    if (![sound.format isEqual:format_]) {
        NSLog(@"Glypha: sound %d is at %.0f Hz, the others at %.0f Hz", which, sound.format.sampleRate, format_.sampleRate);
        return;
    }
    sounds_[which] = sound;
}

// The system stops the engine when the app is interrupted or the output
// changes (headphones in or out), so it is started again here when needed.
bool Engine::running()
{
    if (engine_.isRunning) {
        return true;
    }
    NSError *error = nil;
    if (![engine_ startAndReturnError:&error]) {
        NSLog(@"Glypha: can't start the audio engine: %@", error);
        return false;
    }
    return true;
}

void Engine::play(int which, float volume)
{
    std::lock_guard<std::mutex> lock(mutex_);
    AVAudioPCMBuffer *sound = (which >= 0 && which < kMaxSounds) ? sounds_[which] : nil;
    if (sound == nil || !running()) {
        return;
    }
    // The voice that fell silent longest ago. When all are busy this is the
    // one nearest its end, and its sound is cut short.
    int pick = 0;
    for (int i = 1; i < kVoices; ++i) {
        if (busyUntil_[i] < busyUntil_[pick]) {
            pick = i;
        }
    }
    AVAudioPlayerNode *voice = voices_[pick];
    voice.volume = volume;
    [voice scheduleBuffer:sound atTime:nil options:AVAudioPlayerNodeBufferInterrupts completionHandler:nil];
    if (!voice.isPlaying) {
        [voice play];
    }
    busyUntil_[pick] = NSProcessInfo.processInfo.systemUptime + sound.frameLength / sound.format.sampleRate;
}

void Engine::hold(int which, float volume)
{
    std::lock_guard<std::mutex> lock(mutex_);
    AVAudioPCMBuffer *sound = (which >= 0 && which < kMaxSounds) ? sounds_[which] : nil;
    if (sound == nil) {
        return;
    }
    if (volume <= 0.0f) {
        if (heldSound_ == which) {
            [held_ stop];
            heldSound_ = -1;
        }
        return;
    }
    if (!running()) {
        return;
    }
    held_.volume = volume;
    // Also after the system stopped the engine, and the voice with it.
    if (heldSound_ != which || !held_.isPlaying) {
        [held_ stop];
        [held_ scheduleBuffer:sound atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
        [held_ play];
        heldSound_ = which;
    }
}

}

void GL::Sounds::initContext()
{
    context = new Engine();
}

void GL::Sounds::load(int which, const unsigned char *buf, unsigned bufLen)
{
    static_cast<Engine *>(context)->load(which, buf, bufLen);
}

void GL::Sounds::play(int which, float volume)
{
    static_cast<Engine *>(context)->play(which, volume);
}

void GL::Sounds::hold(int which, float volume)
{
    static_cast<Engine *>(context)->hold(which, volume);
}
