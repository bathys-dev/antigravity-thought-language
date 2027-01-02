# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | **Français** | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **Licence** : [`Apache 2.0-NC` License](../LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

Extension de traduction multilingue sur place des chaînes de pensée pour **Google Antigravity** sur **Windows 10 / Windows 11** (nom affiché de l’extension : **Thought Language**). Traduisez à la demande les **résumés de réflexion** (Thought Summaries) originaux en anglais via une **superposition native caméléon** ou un **panneau traducteur latéral intégré**. L’ensemble des libellés et infobulles s’adapte automatiquement à la langue d’affichage d’Antigravity tout en vous permettant de choisir indépendamment parmi **plus de 45 langues cibles** (avec prise en charge complète de la mise en page RTL de droite à gauche).

- **Plateforme** : Windows 10 / Windows 11 (Nécessite Node.js 18+ ; **macOS n’est pas pris en charge**)
- **Confidentialité locale avant tout (Local-First Privacy)** : Aucune requête automatique en arrière-plan. La traduction ne se déclenche que lorsque la fenêtre active est Antigravity et que le texte copié correspond en mémoire à une entrée `"thinking"` du fichier local `transcript.jsonl` — le texte ordinaire du presse-papiers, le code source et les mots de passe n’ouvrent jamais de fenêtre et ne quittent jamais votre appareil.

---

## Installation

### Option 1 : Installation en une invite dans Antigravity (Recommandé)

Collez directement cette invite dans le chat Antigravity :

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

Ou exécutez la commande slash intégrée :

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Note d’installation automatique pour les agents Antigravity (Windows 10 / 11)** :
> 1. Clonez ce dépôt dans un dossier temporaire et exécutez `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` depuis la racine du dépôt (ou copiez `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib` et `sidecars` dans `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`).
> 2. Une fois l’installation terminée, affichez le lien `[Thought Language](customization://antigravity-thought-language)` afin que l’utilisateur puisse ouvrir et gérer l’extension.

### Option 2 : Installation manuelle via PowerShell

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## Fonctionnalités clés

- **Pré-affichage caméléon instantané `<60ms` et vérification locale** :
  - Dépliez n’importe quel bloc `Réflexion` / `Thought` en anglais, sélectionnez un court extrait (`>= 10` caractères) et appuyez sur `Ctrl+C` (ou clic droit **Copier**). La détection visuelle échantillonne l’arrière-plan sombre ou clair actif et ouvre la superposition en `<60ms` tout en vérifiant localement jusqu’à 24 fichiers `transcript.jsonl` simultanés de conversations et sous-agents `/swarm` (avec hydratation automatique en O(1) depuis la fin de `transcript_full.jsonl` pour les longs textes tronqués).
  - **En-tête épuré et pastille de diagnostic transitoire** : Une fois la traduction terminée normalement, la pastille d’état se masque automatiquement pour conserver un rendu natif sans distraction ; elle n’apparaît que pendant la vérification/traduction, lorsqu’une réflexion est encore en cours d’écriture en streaming (`⏳ Réflexion en cours d’écriture…`, sans requête réseau et avec masquage automatique), ou en cas de repli/erreur d’API personnalisée.
- **Ligne aurore à gauche activée par défaut + curseur de comparaison X-Ray `0%–100%` (`↔`)** :
  - S’ouvre par défaut avec un fin filet dégradé aurore Gemini et la poignée `↔` sur le bord gauche (`0%`), permettant de distinguer d’un coup d’œil les réflexions traduites de la réponse principale du modèle.
  - Faites glisser `↔` de `0%` à `100%` (balayage complet d’un bord à l’autre sans caractère résiduel) pour **comparer en transparence X-Ray le texte original anglais juste en dessous** ; double-cliquez sur `↔` pour basculer rapidement entre `0%` et `38%`, ou cliquez sur **`Original`** dans la barre d’outils flottante non rognée en haut à droite pour afficher/masquer le curseur (lorsque la fenêtre est épinglée et déplacée hors du chat, la partie gauche affiche automatiquement le texte original enregistré).
- **Interface calée sur Antigravity + sélecteur Globe (`🌐`) pour plus de 45 langues** :
  - Tous les boutons, titres et infobulles suivent automatiquement la langue d’affichage d’Antigravity (15 langues d’interface prises en charge : français, anglais, chinois traditionnel/simplifié, japonais, coréen, espagnol, allemand, portugais, russe, etc.).
  - Cliquez sur l’**icône Globe (`🌐`)** en haut à droite pour basculer instantanément entre **`🌐 Suivre Antigravity`** et **plus de 45 langues cibles** (dont l’arabe, l’hébreu, le persan et l’ourdou en RTL) sans scintillement.
- **Suivi Native VSync (144Hz / 165Hz / 240Hz+) du défilement principal et des sous-conteneurs imbriqués Level-2 + multi-écran DPI mixte** :
  - **Molette à l’intérieur de la superposition** : Fait défiler la traduction indépendamment (`Ctrl + Molette` ou `A-` / `A+` ajuste et mémorise la taille de police).
  - **Molette à l’extérieur de la superposition** : Le thread C# compilé dédié synchronisé au VBlank matériel via `DwmFlush()` (`120Hz / 144Hz / 165Hz / 240Hz+`) à 6 ancres concentriques (Micro / Near / Far avec désambiguïsation par priorité au mouvement) suit au pixel physique près aussi bien le **chat principal** que les **sous-zones de défilement imbriquées Level-2** (`Explored files...`), avec masquage fluide aux bords de l’en-tête, du sous-conteneur et de la zone de saisie.
  - Bouton **`Épingler`** (ou glisser l’en-tête) pour fixer à l’écran ; `Esc` ou `✕` pour fermer ; prise en charge native **`Per-Monitor DPI v2`** sur configurations multi-écrans à DPI mixte (y compris les écrans secondaires à coordonnées négatives).
- **Panneau traducteur latéral minimaliste et moteurs multiples** :
  - Ouvrez **Thought Language** via `+` dans le panneau auxiliaire droit d’Antigravity pour **`⚡ Traduire la dernière`** en un clic ou coller librement du texte (`Ctrl + Enter`).
  - Utilise par défaut **Google Traduction** gratuit sans clé API (`translate.googleapis.com`), et prend aussi en charge **Google Gemini API**, **Ollama local 100 % hors ligne** et les **points de terminaison compatibles OpenAI** (comme LM Studio) avec repli automatique optionnel.

---

## Structure du dépôt

```text
antigravity-thought-language/
├── plugin.json                # Manifeste d’extension Antigravity (métadonnées en anglais)
├── README.md                  # Documentation principale (English)
├── docs/                      # Documentation multilingue (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Licence Apache 2.0-NC
├── install.ps1                # Script d’installation et mise à jour Windows 10/11
├── uninstall.ps1              # Désinstallateur (-PurgeData supprime aussi cache et config locaux)
├── preview.ps1                # Script d’aperçu local autonome
├── assets/logo.svg            # Icône de l’extension
├── lib/                       # Configuration, dictionnaires i18n, cache, transcript et moteurs
├── sidecars/thought_panel/    # Service Sidecar et superposition native WPF (popup_host.ps1)
└── tests/                     # Suite de tests automatisés (node --test)
```

## Tests et licence

- Exécuter les tests automatisés :
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- Licence : **[`Apache 2.0-NC` License](../LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`).
