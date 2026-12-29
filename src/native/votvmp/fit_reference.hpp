// Made by tests/native/fit_tool.cpp: where the limbs of the game's own character bend, measured from its surface.
#pragma once
#include "fit.hpp"
namespace fit
{
    inline Shape reference()
    {
        Shape s; s.arms = 1; s.legs = 1; s.depth = 0.96f; s.heel = -6.16f; s.toe = 21.57f; s.leg = 13.23f; s.reach = 94.36f;
        static const V3 j[PARTS] = {{-0.00f, -2.93f, 119.47f}, {0.00f, -2.93f, 119.47f}, {-0.00f, -2.93f, 131.47f}, {-0.00f, -0.19f, 161.38f}, {-0.00f, -0.19f, 170.40f}, {-11.81f, -0.23f, 154.86f}, {-56.70f, 0.34f, 155.02f}, {-90.16f, 0.44f, 154.88f}, {12.94f, -0.24f, 154.81f}, {56.70f, 0.33f, 155.01f}, {90.16f, 0.35f, 155.04f}, {-8.61f, 2.78f, 101.62f}, {-8.65f, 1.14f, 55.31f}, {-9.82f, 0.38f, 7.31f}, {8.59f, 2.79f, 101.62f}, {8.66f, 1.15f, 55.31f}, {9.89f, 0.52f, 7.31f}, };
        for (int i = 0; i < PARTS; ++i) s.joint[i] = j[i];
        return s;
    }
}
