// A thumbstick with no place of its own: its base is wherever the thumb comes
// down, and is dragged along when the thumb goes further than the knob
// reaches. So the thumb can't wander out of it, and turning round takes the
// same short move wherever the thumb has got to.
//
// Only the arithmetic is here, so it can be tested without a screen.

#ifndef GLYPHA_STICK_H
#define GLYPHA_STICK_H

#include <cmath>

struct Stick {
    float reach = 36.0f;    // how far the knob goes from the base
    float deadZone = 8.0f;  // sideways travel that still means "neither way"
    float baseX = 0.0f, baseY = 0.0f;
    float knobX = 0.0f, knobY = 0.0f;
    bool held = false;

    void down(float x, float y)
    {
        held = true;
        baseX = knobX = x;
        baseY = knobY = y;
    }

    void moved(float x, float y)
    {
        knobX = x;
        knobY = y;
        const float dx = x - baseX, dy = y - baseY;
        const float distance = std::sqrt(dx * dx + dy * dy);
        if (distance > reach) {
            const float pull = (distance - reach) / distance;
            baseX += dx * pull;
            baseY += dy * pull;
        }
    }

    void up()
    {
        held = false;
    }

    // -1 left, 0 neither, 1 right
    int direction() const
    {
        const float dx = knobX - baseX;
        if (!held || std::fabs(dx) <= deadZone) {
            return 0;
        }
        return dx < 0.0f ? -1 : 1;
    }
};

#endif
