# Gravador Ágil (`gravagil.sh`)

Interface interativa e de linha de comando em **Bash puro** para captura de vídeo/áudio e visualização ao vivo a partir de **placas de captura USB** no Linux (desenvolvido para **Fedora 44**), usando `ffmpeg` e `ffplay`.

Elimina a necessidade de memorizar parâmetros complexos do FFmpeg: basta conectar sua placa USB, escolher um preset pronto ou responder ao assistente adaptativo passo a passo e começar a gravar.

---

## Principais Recursos

- **Flexível para qualquer placa de captura USB (V4L2 + PipeWire/ALSA):** sem VID:PID ou resoluções fixas no código — a detecção automática (`--detect`) inspeciona formatos, resoluções, taxas de quadros e áudio da placa e salva tudo em `~/.config/gravagil/target.conf` (criado automaticamente na primeira execução).
- **Múltiplos perfis de placa (`--profile`):** mantenha perfis separados em `~/.config/gravagil/targets/<nome>.conf` (ex.: `hdmi`, `vhs`) e alterne direto pela CLI ou pelo menu principal.
- **9 presets prontos + visualização ao vivo + modo personalizado adaptativo:** o assistente consulta os encoders realmente disponíveis no `ffmpeg` instalado e as resoluções/FPS da placa, filtrando opções incompatíveis automaticamente.
- **Presets personalizados nomeados (`--save-preset` / `--use-preset`) e `--last`:** salve receitas recorrentes em `~/.config/gravagil/presets/` para reutilizar em um único comando.
- **Preview simultâneo leve (`-p` / `--preview`):** acompanhe vídeo e áudio no `ffplay` enquanto grava (com redução leve para `≤640px` no pipe em entradas `yuyv422`, economizando RAM e CPU sem afetar o arquivo gravado).
- **Filtros de vídeo e áudio integrados:** desentrelaçamento (`--deinterlace` / `bwdif`), recorte de bordas/overscan (`--crop`), correção de proporção (`--aspect`), ganho de volume com limiter automático contra clipping (`--audio-gain`) e sincronia A/V (`--audio-offset`).
- **Automação de captura:** contagem regressiva (`--delay`), duração programada (`-t` / `--duration`) e divisão automática em segmentos (`--split`).
- **Aceleração por GPU com proteção (`--hw`):** suporta `nvenc`, `vaapi` e `qsv` com `timeout`, proteção via sysfs contra travamentos em GPUs Intel legadas e fallback automático para CPU.
- **Confiabilidade e diagnóstico:** modo `--dry-run` 100% passivo, verificação de dispositivo ocupado, estimativa de espaço em disco (GB/h e tempo máximo), aviso de desempenho em tempo real, teste de nível de áudio (`--audio-test`), encerramento limpo (`q` / `Ctrl+C`), verificação automática pós-gravação com `ffprobe` e notificação no desktop (`notify-send`).

---

## O que é o FFmpeg?

O **[FFmpeg](https://ffmpeg.org/)** é um conjunto de ferramentas e bibliotecas livres e de código aberto amplamente utilizado para gravar, converter, filtrar e transmitir áudio e vídeo pela linha de comando. Ele é o motor multimídia por trás do `gravagil.sh`, garantindo alto desempenho, baixo consumo de recursos e suporte a dezenas de codecs, containers e aceleração por GPU.

Neste projeto, três utilitários da suíte FFmpeg trabalham em conjunto:
- **`ffmpeg`:** captura o vídeo (V4L2) e o áudio (PipeWire/ALSA), aplica filtros em tempo real e codifica o arquivo final.
- **`ffplay`:** exibe a visualização ao vivo e o preview simultâneo com baixa latência.
- **`ffprobe`:** inspeciona o arquivo ao final da gravação para validar duração, FPS efetivo, bitrate e trilhas gravadas.

O papel do **Gravador Ágil** é atuar como uma camada interativa e prática sobre esse motor — montando automaticamente comandos confiáveis e ajustados para tempo real sem exigir que você memorize parâmetros complexos.

---

## Hardware de Referência: Placa de Captura MS2131

Embora o `gravagil.sh` se adapte automaticamente a qualquer placa de captura USB compatível com V4L2 via `--detect`, o projeto foi desenvolvido e validado usando uma placa de captura externa **HDMI para USB 3.0** baseada no chip **MacroSilicon MS2131** (identificada no Linux como `MACROSILICON USB3 Video` — `345f:2131`, perfil de exemplo em [examples/target.conf](examples/target.conf)).

O **MS2131** é um controlador de captura bastante popular por unir ótimo custo-benefício com operação **plug-and-play** nos padrões nativos **UVC** (*USB Video Class*) e **UAC** (*USB Audio Class*), funcionando diretamente no kernel Linux (V4L2 + PipeWire/ALSA) sem exigir drivers proprietários. Como evolução direta do MS2130, seu principal diferencial é o suporte integrado a **saída HDMI *loop-out* (*passthrough*)**, permitindo enviar o vídeo em tempo real para uma TV ou monitor enquanto o computador grava o sinal.

| Conexões HDMI (Entrada e Loop-out) | Conexão USB 3.0 e Áudio P2 (Fone / Microfone) |
| :---: | :---: |
| ![Placa de captura MS2131 — lado HDMI](img/hdmi.png) | ![Placa de captura MS2131 — lado USB 3.0 e áudio](img/usb.png) |

**Características desta unidade:**
- **Construção:** carcaça compacta em alumínio escovado preto com bordas chanfradas (`4K ULTRAHD / USB 3.0 HDTV Video Capture`, linha `FY`, com suporte a `HDCP 2.2 / EDID`).
- **Conectividade HDMI:** entrada **`INPUT`** (para consoles, câmeras, PCs ou decodificadores) e saída **`OUTPUT`** (*loop-out* sem latência para monitor/TV).
- **Conectividade USB e Áudio:** interface **`USB 3.0`** (Tipo-A azul), saída **P2 3,5 mm para fone de ouvido** (monitoramento local) e entrada **P2 3,5 mm para microfone**.
- **Captura real via USB:** entrega vídeo em **YUYV (`yuyv422`)** sem compressão e **MJPEG (`mjpeg`)** em até **1080p @ 60 fps** (além de resoluções intermediárias em 60/50/30/20/10 fps e `3840x2160` @ 18 fps), com áudio USB integrado em **48 kHz, 16 bits, estéreo**.

---

## Pré-requisitos

- **Sistema operacional:** Linux (testado no **Fedora 44**) com **Bash 4+**.
- **Pacotes obrigatórios:**
  - `ffmpeg` (inclui `ffplay` e `ffprobe`)
  - `v4l-utils` (`v4l2-ctl`)
  - `systemd-udev` (`udevadm`)
  - `pipewire-utils` (`pactl`) e/ou `alsa-utils` (`arecord`)
- **Pacotes opcionais (recomendados):**
  - `libnotify` (`notify-send`, notificações ao finalizar gravações)
  - `psmisc` (`fuser`) ou `lsof` (detecção de dispositivo `/dev/video*` em uso)

### Instalação das dependências no Fedora

```bash
sudo dnf install v4l-utils systemd-udev pipewire-utils alsa-utils libnotify psmisc
```

Para ter acesso a todos os encoders (`libx264`, `libx265`, `libvpx-vp9`, `libopus`, `libmp3lame`, etc.), recomenda-se o `ffmpeg` completo do **RPM Fusion** no lugar do `ffmpeg-free`:

```bash
sudo dnf swap ffmpeg-free ffmpeg --allowerasing
```

### Permissão de acesso à placa de captura

Garanta que o seu usuário pertence ao grupo `video` (faça logout e login novamente após adicionar):

```bash
sudo usermod -aG video "$USER"
```

---

## Instalação e Início Rápido

```bash
git clone https://github.com/danmadeira/gravador-agil.git
cd gravador-agil
chmod +x gravagil.sh
```

1. **Detectar sua placa de captura USB e gerar `~/.config/gravagil/target.conf`:**
   ```bash
   ./gravagil.sh --detect
   ```
   *(Se você pular esta etapa e rodar `./gravagil.sh` diretamente, o script detecta a placa e cria o `target.conf` automaticamente.)*

2. **Verificar dependências, placa de vídeo, áudio e espaço em disco:**
   ```bash
   ./gravagil.sh --check
   ```

3. **Abrir o menu interativo:**
   ```bash
   ./gravagil.sh
   ```

---

## Menu Principal e Presets Prontos

Os presets abaixo adaptam-se automaticamente às resoluções, FPS e áudio nativo definidos no seu `target.conf` (exibidos abaixo para uma placa Full HD 30fps / 48 kHz Estéreo):

| # | Opção / Preset | Resolução / FPS | Vídeo | Áudio | Container | Indicação |
| :---: | :--- | :--- | :--- | :--- | :---: | :--- |
| 1 | Full HD Universal | `1920x1080` @ 30fps | H.264 (CRF 20, ~8–12M) | AAC `192k` | `.mp4` | Máxima compatibilidade (TVs, celulares, editores) |
| 2 | HD Compacto | `1280x720` @ 30fps | H.264 (CRF 22, ~3–5M) | AAC `128k` | `.mp4` | Arquivos leves para compartilhamento rápido |
| 3 | Full HD Seguro | `1920x1080` @ 30fps | H.264 (CRF 19, ~9–14M) | AAC `256k` | `.mkv` | Gravações longas (resistente a interrupções) |
| 4 | Full HD Alta Eficiência | `1920x1080` @ 30fps | H.265 (CRF 23, ~5–8M) | Opus `192k` | `.mkv` | Ótima qualidade ocupando menos disco |
| 5 | HD Alta Eficiência | `1280x720` @ 30fps | H.265 (CRF 24, ~2–3,5M) | AAC `128k` | `.mp4` | Compacto em 720p (com tag `hvc1`) |
| 6 | Full HD Web | `1920x1080` @ 30fps | VP9 (CRF 30, ~5–8M) | Opus `192k` | `.webm` | Padrão aberto para web |
| 7 | HD Web | `1280x720` @ 30fps | VP9 (CRF 32, ~2–4M) | Opus `128k` | `.webm` | Padrão aberto leve para web |
| 8 | Full HD Clássico | `1920x1080` @ 30fps | MPEG-2 (`12M`) | MP3 `256k` | `.mpg` | Compatibilidade clássica / legado |
| 9 | Full HD Edição / CPU Leve | `1920x1080` @ 30fps | MJPEG (`copy` nativo) | AAC `256k` | `.mkv` | Uso mínimo de CPU e edição ágil |
| 10 | **Apenas visualizar ao vivo** | `1920x1080` @ 30fps | Preview `ffplay` | Ao vivo | — | Monitorar o sinal sem gravar arquivo |
| 11 | **Personalizado** | Livre | Adaptativo | Livre | Livre | Passo a passo completo (H.264/H.265/AV1/VP9/VP8/ProRes/FFV1/Raw...) |
| 12 | **Presets salvos / última** | Salvo | Salvo | Salvo | Salvo | Repetir `last.conf`, usar, salvar ou remover presets nomeados |
| 13 | **Testar sinal de áudio** | — | — | `volumedetect` | — | Mede volume médio e pico em dB (2s) |
| 14 | **Preview durante gravação** | — | ON / OFF | — | — | Ativa/desativa preview simultâneo no `ffplay` |
| 15 | **Trocar / redetectar placa** | — | Perfis USB | — | — | Redetectar hardware, alternar ou criar perfil em `targets/` |

Para encerrar qualquer gravação com segurança (gravando corretamente o índice/trailer do arquivo), pressione **`q`** ou **`Ctrl+C`**.

---

## Exemplos de Uso

### Gravação rápida com menu ou nome personalizado
```bash
# Abre o menu interativo salvando na pasta atual
./gravagil.sh

# Define o nome do arquivo (a extensão é adicionada automaticamente)
./gravagil.sh aula01

# Salva em outra pasta (criada automaticamente se não existir)
./gravagil.sh ~/Videos/capturas/
```

### Preset direto com timer, atraso inicial e preview simultâneo
```bash
# Preset 1 (Full HD H.264 .mp4), aguarda 5s, grava 30 min com preview ao vivo
./gravagil.sh -P 1 --delay 5s -t 30m -p ~/Videos/aula.mp4
```

### Captura de VHS / fontes analógicas (4:3, desentrelaçamento, recorte e ganho)
```bash
# Cria um perfil separado para a placa VHS
./gravagil.sh --detect --profile vhs

# Grava desentrelaçado, recortando bordas, corrigindo DAR para 4:3,
# aplicando +6dB (com limiter automático) e dividindo a cada 1 hora
./gravagil.sh --profile vhs -P 3 --deinterlace --crop 704:464:8:8 --aspect 4:3 \
  --audio-gain +6dB --split 1h ~/Videos/vhs/fita01
```

### Salvar e reutilizar presets personalizados
```bash
# Salva a configuração escolhida no modo personalizado (ou com -P) como 'vhs-padrao'
./gravagil.sh --save-preset vhs-padrao

# Lista todos os presets personalizados salvos
./gravagil.sh --list-presets

# Executa um preset salvo diretamente (pode combinar com filtros extras)
./gravagil.sh --use-preset vhs-padrao --audio-offset +120ms -t 1h30m

# Repete a última configuração usada no modo personalizado
./gravagil.sh --last
```

### Simulação (`--dry-run`), GPU e diagnóstico
```bash
# Simula o comando completo (resumo, estimativa de disco e comando FFmpeg) sem gravar
./gravagil.sh -P 4 --hw auto --dry-run

# Lista todos os perfis de placas de captura cadastrados
./gravagil.sh --list-profiles

# Testa apenas o sinal de áudio da placa por 2 segundos (dB médio e pico)
./gravagil.sh --audio-test
```

---

## Estrutura de Configuração (`~/.config/gravagil/`)

```text
~/.config/gravagil/
├── target.conf           # Perfil padrão da placa de captura (gerado por --detect)
├── last.conf             # Última configuração gravada no Modo Personalizado
├── targets/              # Perfis extras de placas (--profile <nome>)
│   └── vhs.conf
└── presets/              # Presets personalizados nomeados (--save-preset <nome>)
    └── aula.conf
```

O repositório inclui um arquivo de exemplo real em [examples/target.conf](examples/target.conf) (gerado para uma placa `MACROSILICON USB3 Video` — `345f:2131`).

### Sobre a detecção de áudio (PipeWire e ALSA)
O campo `TARGET_AUDIO_PW_SOURCE` no `target.conf` guarda a fonte exata do PipeWire detectada (por exemplo, `alsa_input.usb-MACROSILICON_USB3_Video_20260128-02.analog-stereo`). Caso a placa mude de porta USB ou o nome altere, o script faz fallback automático nesta ordem:
1. Fonte exata em `TARGET_AUDIO_PW_SOURCE` (se ativa no PipeWire)
2. Busca no PipeWire por `TARGET_VID:TARGET_PID`
3. Busca no PipeWire por padrão `TARGET_AUDIO_PW_MATCH`
4. Fallback ALSA via sysfs (`TARGET_VID:TARGET_PID`) e `arecord -l` (`TARGET_AUDIO_ALSA_MATCH`)

Você também pode editar `TARGET_AUDIO_PW_SOURCE` manualmente para usar um microfone ou interface de áudio externa junto com uma placa de captura sem áudio integrado.

---

## Referência de Opções (CLI)

| Opção | Descrição |
| :--- | :--- |
| `--detect` | Detecta a placa de captura USB conectada e cria/atualiza o perfil ativo |
| `--profile <nome>` | Usa o perfil `~/.config/gravagil/targets/<nome>.conf` (`default` = `target.conf`) |
| `--list-profiles` | Lista os perfis de placas de captura salvos |
| `--hw [modo]` | Aceleração por GPU: `auto`, `vaapi`, `nvenc`, `qsv` ou `cpu` (fallback automático) |
| `--deinterlace` | Aplica desentrelaçamento `bwdif` (VHS / 480i / 576i / 1080i) |
| `--crop <espec>` | Recorte de bordas (`L:A`, `L:A:X:Y`, `LxA`, `LxA+X+Y`) |
| `--aspect <prop>` | Define razão de aspecto / DAR (`4:3`, `16:9`, `16:10`, `1.333`) |
| `--audio-gain <val>` | Ganho de áudio (`+6dB`, `-3dB`, `1.5`, `150%`; aplica `alimiter` se > 0 dB) |
| `--audio-offset <val>` | Compensação de sincronia do áudio (`+150ms`, `-100ms`, `0.2s`) |
| `-o`, `--output <caminho>` | Define pasta e/ou nome do arquivo de saída (pula pergunta de nome) |
| `-P`, `--preset <1-9>` | Inicia diretamente o preset `1` a `9` sem abrir o menu |
| `--last` | Repete imediatamente a última configuração personalizada (`last.conf`) |
| `--use-preset <nome>` | Carrega e executa um preset personalizado salvo |
| `--save-preset <nome>` | Salva a configuração atual como preset personalizado nomeado |
| `--list-presets` | Lista os presets personalizados salvos |
| `-p`, `--preview` | Exibe preview ao vivo (`ffplay`) simultaneamente à gravação |
| `--delay <tempo>` | Contagem regressiva antes de iniciar (`5s`, `10s`, `1m`) |
| `-t`, `--duration <tempo>` | Encerra automaticamente após o tempo (`30s`, `45m`, `1h30m`, `01:30:00`) |
| `--split <tempo>` | Divide a gravação em segmentos sequenciais (`30m`, `1h`, `00:30:00`) |
| `--dry-run` | Simula a captura exibindo resumo, disco e comando FFmpeg sem gravar |
| `--check` | Verifica dependências, `target.conf`, vídeo, áudio e espaço livre |
| `--audio-test` | Mede o sinal de áudio por 2 segundos (`volumedetect`) e encerra |
| `-h`, `--help` | Exibe a ajuda completa |

---

## Autor e Licença

- **Versão:** 1.0
- **Autor:** Daniel Madeira
- **Licença:** [MIT](LICENSE)
