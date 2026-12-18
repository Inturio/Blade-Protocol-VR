#pragma once

#include "playback.hpp"
#include <RED4ext/RED4ext.hpp>

namespace pco::climb {
bool connect(std::span<const uint8_t> image, RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk);
bool disconnect();
bool registerNatives();
bool support(Bone* pose, int32_t count);
bool feet(Bone* pose, int32_t count);
bool readBodyFrame(float (&origin)[3], float (&rotation)[4]);
}
