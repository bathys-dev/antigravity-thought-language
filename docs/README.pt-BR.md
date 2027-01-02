# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | **Português (BR)** | [Русский](README.ru.md) | [العربية](README.ar.md)

> **Licença**: [`Apache 2.0-NC` License](../LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

Plugin de tradução multilíngue no local para cadeias de pensamento do **Google Antigravity** no **Windows 10 / Windows 11** (nome exibido do plugin: **Thought Language**). Traduza sob demanda os **resumos de pensamento** (Thought Summaries) originais em inglês por meio de uma **sobreposição nativa camaleônica** ou de um **painel tradutor lateral integrado**. Todos os botões e dicas de interface seguem automaticamente o idioma de exibição do Antigravity, permitindo escolher de forma independente entre **mais de 45 idiomas de destino** (com suporte completo a layout RTL da direita para a esquerda).

- **Plataforma**: Windows 10 / Windows 11 (Requer Node.js 18+; **macOS não é suportado**)
- **Privacidade local em primeiro lugar (Local-First Privacy)**: Zero requisições automáticas em segundo plano. A tradução só é acionada quando a janela ativa é o Antigravity e o texto copiado corresponde na memória a um registro `"thinking"` no `transcript.jsonl` local — textos comuns da área de transferência, códigos-fonte e senhas nunca abrem popups e nunca saem do seu dispositivo.

---

## Instalação

### Opção 1: Instalação com um prompt no Antigravity (Recomendado)

Cole este comando diretamente no chat do Antigravity:

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

Ou execute o comando de barra integrado:

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Instruções de instalação automática para agentes Antigravity (Windows 10 / 11)**:
> 1. Clone este repositório em uma pasta temporária e execute `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` na raiz do repositório (ou copie `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib` e `sidecars` para `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`).
> 2. Após concluir, apresente o link `[Thought Language](customization://antigravity-thought-language)` para que o usuário possa abrir e gerenciar o plugin.

### Opção 2: Instalação manual via PowerShell

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## Principais recursos

- **Pré-exibição camaleônica instantânea `<60ms` e verificação local**:
  - Expanda qualquer bloco `Pensamento` / `Thought` em inglês, selecione um trecho curto (`>= 10` caracteres) e pressione `Ctrl+C` (ou clique com o botão direito em **Copiar**). A detecção visual amostra o fundo escuro ou claro ativo e exibe a sobreposição no local em `<60ms`, verificando localmente até 24 arquivos `transcript.jsonl` simultâneos de conversas e subagentes `/swarm` (hidratando automaticamente pensamentos longos truncados a partir do final de `transcript_full.jsonl` em tempo O(1)).
  - **Cabeçalho limpo e pílula de diagnóstico transitória**: Quando a tradução normal termina, a pílula de status se oculta automaticamente para manter o visual nativo limpo; ela aparece apenas durante a verificação/tradução, enquanto o pensamento ainda está sendo gravado via streaming (`⏳ Pensamento sendo gravado…`, com zero requisições de rede e fechamento suave automático), ou em caso de fallback/erro de API personalizada.
- **Linha aurora à esquerda ativa por padrão + controle deslizante X-Ray `0%–100%` (`↔`)**:
  - Abre por padrão com uma linha gradiente aurora Gemini e o botão `↔` na borda esquerda (`0%`), diferenciando imediatamente blocos de pensamento traduzidos da resposta principal do modelo abaixo.
  - Arraste `↔` suavemente de `0%` a `100%` (varredura total de ponta a ponta sem caracteres residuais) para **comparar em raio-X o texto original em inglês diretamente abaixo** através de vidro transparente real; dê duplo clique em `↔` para alternar rapidamente entre `0%` e `38%`, ou clique em **`Original`** na barra superior flutuante sem recorte para ligar/desligar o controle deslizante (ao fixar e mover a janela para fora do chat, o lado esquerdo renderiza automaticamente o texto original salvo).
- **Interface sincronizada com o Antigravity + seletor Globo (`🌐`) com mais de 45 idiomas**:
  - Todos os botões, títulos e dicas seguem automaticamente o idioma de exibição do Antigravity (15 idiomas de interface, incluindo português, inglês, chinês tradicional/simplificado, japonês, coreano, espanhol, francês, alemão, russo, etc.).
  - Clique no **ícone de Globo (`🌐`)** no canto superior direito para alternar instantaneamente entre **`🌐 Seguir Antigravity`** e **mais de 45 idiomas de tradução** (incluindo árabe, hebraico, persa e urdu com suporte RTL) sem cintilação.
- **Rastreamento Native VSync (144Hz / 165Hz / 240Hz+) do chat externo e sub-rolagens aninhadas Level-2 + DPI misto**:
  - **Roda do mouse dentro da sobreposição**: Rola a tradução de forma independente (`Ctrl + Roda` ou `A-` / `A+` ajusta e memoriza o tamanho da fonte).
  - **Roda do mouse fora da sobreposição**: A thread C# compilada dedicada com sincronização VBlank de hardware `DwmFlush()` (`120Hz / 144Hz / 165Hz / 240Hz+`) e 6 âncoras concêntricas (Micro / Near / Far com desambiguação por prioridade de movimento) acompanha com precisão de 1 pixel físico tanto o **chat principal** quanto **subcontêineres de rolagem aninhados Level-2** (`Explored files...`), recortando suavemente nas bordas superiores, limites do subcontêiner e caixa de mensagem inferior.
  - Clique em **`Fixar`** (ou arraste o cabeçalho) para fixar na tela; `Esc` ou `✕` para fechar; suporte nativo a **`Per-Monitor DPI v2`** em múltiplos monitores com DPI misto (incluindo monitores secundários com coordenadas negativas).
- **Painel tradutor lateral minimalista e múltiplos motores**:
  - Abra **Thought Language** pelo botão `+` no painel auxiliar direito do Antigravity para usar **`⚡ Traduzir último`** com um clique ou colar textos livremente (`Ctrl + Enter`).
  - Usa **Google Tradutor** gratuito sem chave de API (`translate.googleapis.com`) por padrão, além de suportar **Google Gemini API**, **Ollama local 100% offline** e **endpoints compatíveis com OpenAI** (como LM Studio) com fallback automático opcional.

---

## Estrutura do repositório

```text
antigravity-thought-language/
├── plugin.json                # Manifesto do plugin Antigravity (metadados em inglês)
├── README.md                  # Documentação principal (English)
├── docs/                      # Documentação multilíngue (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Licença Apache 2.0-NC
├── install.ps1                # Instalador e atualizador para Windows 10/11
├── uninstall.ps1              # Desinstalador (-PurgeData remove também cache e ajustes locais)
├── preview.ps1                # Script de pré-visualização local independente
├── assets/logo.svg            # Ícone do plugin
├── lib/                       # Configuração, dicionários i18n, cache, transcript e motores
├── sidecars/thought_panel/    # Serviço Sidecar e sobreposição nativa WPF (popup_host.ps1)
└── tests/                     # Suíte de testes automatizados (node --test)
```

## Testes e licença

- Executar testes automatizados:
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- Licença: **[`Apache 2.0-NC` License](../LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`).
