#pragma once

#include <RED4ext/RED4ext.hpp>

namespace pco::body {
bool connect(RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk);
bool disconnect();
bool registerNatives();
}
