#pragma once

#include <RED4ext/RED4ext.hpp>
#include <span>

namespace pco::victim {
bool connect(std::span<const uint8_t> port, RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk);
bool disconnect();
bool registerNatives();
}
