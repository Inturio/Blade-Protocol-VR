#pragma once

#include <RED4ext/RED4ext.hpp>

// Réponses de quelques fonctions de script du port, corrigées au passage. Le port n'est pas modifié : seule l'entrée de
// la fonction dans la table du jeu mène d'abord ici, et la fonction d'origine est toujours appelée.
namespace pco::bridge {
bool connect(RED4ext::v1::PluginHandle plugin, const RED4ext::v1::Sdk* sdk);
bool disconnect();
bool registerNatives();
}
