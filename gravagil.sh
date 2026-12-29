#!/usr/bin/env bash
# ==============================================================================
# Gravador Ágil (gravagil.sh)
# ------------------------------------------------------------------------------
# Versão:  1.0
# Autor:   Daniel Madeira
# Licença: MIT
#
# Descrição:
#   Interface interativa e de linha de comando em Bash para captura de vídeo e
#   áudio (e visualização ao vivo) a partir de placas de captura USB (V4L2 +
#   PipeWire/ALSA) usando FFmpeg e FFplay, eliminando a necessidade de memorizar
#   parâmetros complexos. Suporta detecção automática de hardware com perfis
#   salvos em ~/.config/gravagil/target.conf (e targets/<nome>.conf), presets
#   prontos e personalizados, modo passo a passo adaptativo, filtros de vídeo e
#   áudio, preview simultâneo, segmentação, contagem regressiva, aceleração por
#   hardware com fallback seguro para CPU e verificação pós-gravação com ffprobe.
#
# Pré-requisitos:
#   - Sistema operacional: Linux (desenvolvido para Fedora 44) com Bash 4+
#   - Obrigatórios:
#       * ffmpeg e ffplay (pacote 'ffmpeg' — no Fedora, prefira a versão completa
#         do RPM Fusion: 'sudo dnf swap ffmpeg-free ffmpeg --allowerasing')
#       * v4l2-ctl (pacote 'v4l-utils')
#       * udevadm (pacote 'systemd-udev')
#       * pactl (pacote 'pipewire-utils') e/ou arecord (pacote 'alsa-utils')
#   - Opcionais (recomendados):
#       * ffprobe (incluído no 'ffmpeg', para verificação pós-gravação)
#       * notify-send (pacote 'libnotify', para notificações de desktop)
#       * fuser ('psmisc') ou lsof (para detectar dispositivo de vídeo ocupado)
#   - Permissões: usuário pertencente ao grupo 'video' (leitura/escrita em /dev/video*)
#
# Ajuda (--help):
#   Uso: gravagil.sh [opções] [caminho_ou_arquivo_de_saida]
#
#   Interface interativa em Bash para captura e visualização via placas de captura
#   USB (V4L2 + PipeWire/ALSA) no Fedora 44.
#   Perfil de hardware ativo: ~/.config/gravagil/target.conf
#
#   Opções de hardware e perfis:
#         --detect              Detecta a placa de captura USB conectada e cria/atualiza
#                               o perfil ativo (também roda automaticamente se ausente).
#         --profile <nome>      Seleciona um perfil de placa em ~/.config/gravagil/targets/<nome>.conf
#                               (use 'default' para ~/.config/gravagil/target.conf).
#         --list-profiles       Lista os perfis de placas de captura salvos e sai.
#         --hw [modo]           Aceleração por GPU: auto (padrão), vaapi, nvenc, qsv ou cpu.
#                               Faz fallback automático para CPU se a GPU não suportar o codec.
#
#   Filtros de vídeo e áudio:
#         --deinterlace         Aplica desentrelaçamento bwdif (ideal para VHS / 480i / 1080i).
#         --crop <espec>        Recorta bordas/overscan (ex.: 1440:1080, 704:464:8:8, 1440x1080+240+0).
#         --aspect <prop>       Define proporção de tela / DAR (ex.: 4:3, 16:9, 16:10, 1.333).
#         --audio-gain <val>    Ajusta ganho do áudio (ex.: +6dB, -3dB, 1.5, 150%; aplica limiter > 0dB).
#         --audio-offset <val>  Ajusta sincronia do áudio (ex.: +150ms, -100ms, 0.2s).
#
#   Opções de saída, presets e execução:
#     -o, --output <caminho>    Define o caminho e/ou nome do arquivo de saída
#                               (pula a pergunta de nome no modo personalizado).
#     -P, --preset <1-9>        Inicia diretamente o preset N sem abrir o menu.
#         --last                Repete imediatamente a última configuração personalizada.
#         --use-preset <nome>   Carrega e executa um preset personalizado salvo.
#         --save-preset <nome>  Salva a configuração personalizada atual com o nome informado.
#         --list-presets        Lista os presets personalizados salvos e sai.
#     -p, --preview             Exibe preview ao vivo (ffplay) simultaneamente à gravação.
#         --delay <tempo>       Contagem regressiva antes de iniciar (ex.: 5s, 10s, 1m).
#     -t, --duration <tempo>    Encerra automaticamente após o tempo (ex.: 30s, 45m, 1h30m, 01:30:00).
#         --split <tempo>       Divide a gravação em segmentos (ex.: 30m, 1h, 00:30:00).
#         --dry-run             Mostra resumo, estimativa de disco e comando FFmpeg sem gravar.
#
#   Diagnóstico:
#         --check               Verifica dependências, perfil target.conf, hardware e áudio.
#         --audio-test          Executa apenas o teste de nível de áudio (2s) e sai.
#     -h, --help                Exibe esta ajuda.
#
#   Exemplos:
#     gravagil.sh --detect                                    # Detecta placa padrão (target.conf)
#     gravagil.sh --detect --profile vhs                      # Salva perfil separado 'vhs'
#     gravagil.sh --profile vhs --deinterlace --aspect 4:3    # Captura VHS 4:3 desentrelaçado
#     gravagil.sh -P 1 --delay 5s -t 30m ~/Videos/aula.mp4    # Preset 1, delay 5s, 30 min
#     gravagil.sh --use-preset vhs --audio-gain +6dB          # Usa preset salvo com ganho +6dB
#     gravagil.sh --preset 4 --hw auto --dry-run              # Simula comando H.265 sem gravar
#
# Licença MIT — Copyright (c) 2026 Daniel Madeira
#   É concedida permissão, gratuitamente, a qualquer pessoa que obtenha uma cópia
#   deste software para usar, copiar, modificar, mesclar, publicar, distribuir,
#   sublicenciar e/ou vender cópias, sujeito à manutenção deste aviso de copyright
#   e permissão. O software é fornecido "como está", sem garantia de qualquer tipo.
# ==============================================================================

set -uo pipefail

# ------------------------------------------------------------------------------
# Constantes e estado global
# ------------------------------------------------------------------------------
readonly CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gravagil"
readonly TARGETS_DIR="${CONFIG_DIR}/targets"
readonly PRESETS_DIR="${CONFIG_DIR}/presets"
TARGET_CONFIG_FILE="${CONFIG_DIR}/target.conf"
ACTIVE_PROFILE_NAME="default"
readonly LAST_CONFIG_FILE="${CONFIG_DIR}/last.conf"

# Perfil da placa alvo (carregado de ~/.config/gravagil/target.conf ou --detect)
TARGET_NAME=""
TARGET_VID=""
TARGET_PID=""
TARGET_INPUT_FORMATS=""
TARGET_DEFAULT_INPUT_FMT="yuyv422"
TARGET_PREVIEW_INPUT_FMT="mjpeg"
TARGET_PRESET_FHD_RES="1920x1080"
TARGET_PRESET_HD_RES="1280x720"
TARGET_PRESET_FPS="30"
TARGET_PREVIEW_RES="1920x1080"
TARGET_PREVIEW_FPS="30"
TARGET_HAS_AUDIO="1"
TARGET_AUDIO_PW_SOURCE=""
TARGET_AUDIO_PW_MATCH=""
TARGET_AUDIO_ALSA_MATCH=""
TARGET_AUDIO_SAMPLE_RATE="48000"
TARGET_AUDIO_SAMPLE_RATES="48000"
TARGET_AUDIO_BITS="16"
TARGET_AUDIO_CHANNELS="2"
declare -a TARGET_MODES=()

OUTPUT_DIR="$PWD"
CLI_OUTPUT_SPECIFIED=0
CLI_OUTPUT_NAME=""
CLI_PRESET=""
CLI_USE_LAST=0
CLI_DRY_RUN=0
CLI_AUDIO_TEST=0
CLI_DETECT=0
CLI_PROFILE=""
CLI_LIST_PROFILES=0
CLI_SAVE_PRESET=""
CLI_USE_PRESET=""
CLI_LIST_PRESETS=0
CLI_PREVIEW_WHILE_REC=0
CLI_DURATION_SEC=""
CLI_DURATION_RAW=""
CLI_DELAY_SEC=""
CLI_DELAY_RAW=""
CLI_SPLIT_SEC=""
CLI_SPLIT_RAW=""
CLI_HW_MODE="cpu"        # cpu | auto | vaapi | nvenc | qsv
CLI_HW_EXPLICIT=0
CLI_DEINTERLACE=0
CLI_AUDIO_OFFSET_SEC=""
CLI_AUDIO_OFFSET_RAW=""
CLI_AUDIO_GAIN=""
CLI_AUDIO_GAIN_RAW=""
CLI_AUDIO_GAIN_BOOST=0
CLI_CROP=""
CLI_ASPECT=""
CUSTOM_TOTAL_STEPS=10

# Cores ANSI (apenas quando stdout é um terminal)
if [[ -t 1 ]]; then
    readonly C_RESET=$'\033[0m'
    readonly C_BOLD=$'\033[1m'
    readonly C_DIM=$'\033[2m'
    readonly C_RED=$'\033[31m'
    readonly C_GREEN=$'\033[32m'
    readonly C_YELLOW=$'\033[33m'
    readonly C_CYAN=$'\033[36m'
    readonly C_BLUE=$'\033[34m'
else
    readonly C_RESET=""
    readonly C_BOLD=""
    readonly C_DIM=""
    readonly C_RED=""
    readonly C_GREEN=""
    readonly C_YELLOW=""
    readonly C_CYAN=""
    readonly C_BLUE=""
fi

declare -A AVAILABLE_ENCODERS=()

VIDEO_DEV=""
AUDIO_BACKEND=""
AUDIO_INPUT=""
AUDIO_DESC=""
AUDIO_AVAILABLE=0

# Variáveis de configuração da gravação atual
CFG_LABEL=""
CFG_VCODEC_ID=""
CFG_VCODEC_NAME=""
CFG_VENCODER=""
CFG_CONTAINER=""
CFG_ACODEC_ID=""
CFG_ACODEC_NAME=""
CFG_AENCODER=""
CFG_INPUT_FMT="yuyv422"
CFG_VIDEO_COPY=0
CFG_RESOLUTION="1920x1080"
CFG_FPS="30"
CFG_QUALITY_MODE=""      # crf | qv | bitrate | prores | lossless | copy
CFG_CRF=""
CFG_QV=""
CFG_VBITRATE=""
CFG_VMAXRATE=""
CFG_VBUFSIZE=""
CFG_SVT_MBR=""
CFG_PRORES_PROFILE=""
CFG_QUALITY_DESC=""
CFG_ABITRATE=""
CFG_ASAMPLE_RATE="48000"
CFG_ACHANNELS="2"
CFG_HW_MODE="cpu"
CFG_HW_ACTIVE=""         # "" | vaapi | nvenc | qsv
CFG_DEINTERLACE=0
CFG_AUDIO_OFFSET_SEC=""
CFG_AUDIO_OFFSET_RAW=""
CFG_AUDIO_GAIN=""
CFG_AUDIO_GAIN_RAW=""
CFG_AUDIO_GAIN_BOOST=0
CFG_CROP=""
CFG_ASPECT=""
CFG_OUTPUT_FILE=""
CFG_SEGMENT_PREFIX=""

# ------------------------------------------------------------------------------
# Utilitários de exibição, leitura e parsing de tempo/offset
# ------------------------------------------------------------------------------
print_banner() {
    local dev_label="${TARGET_NAME:-Placa de Captura USB}"
    local id_label=""
    if [[ -n "$TARGET_VID" && -n "$TARGET_PID" ]]; then
        id_label=" (${TARGET_VID}:${TARGET_PID})"
    fi
    local prof_label=""
    if [[ "$ACTIVE_PROFILE_NAME" != "default" ]]; then
        prof_label=" [${ACTIVE_PROFILE_NAME}]"
    fi
    echo ""
    echo "${C_CYAN}${C_BOLD}======================================================================${C_RESET}"
    echo "${C_CYAN}${C_BOLD}  Gravador Ágil (gravagil.sh) — ${dev_label}${id_label}${prof_label}${C_RESET}"
    echo "${C_CYAN}${C_BOLD}======================================================================${C_RESET}"
}

print_section() {
    local title="$1"
    echo ""
    echo "${C_BLUE}${C_BOLD}--- ${title} ---${C_RESET}"
}

print_info() {
    echo "${C_CYAN}[INFO]${C_RESET} $*"
}

print_ok() {
    echo "${C_GREEN}[OK]${C_RESET} $*"
}

print_warn() {
    echo "${C_YELLOW}[AVISO]${C_RESET} $*" >&2
}

print_error() {
    echo "${C_RED}[ERRO]${C_RESET} $*" >&2
}

# Lê um número inteiro entre min e max; se allow_zero=1, aceita 0 (sair/voltar).
# Resultado devolvido na variável global REPLY_NUM. Retorna 1 apenas em EOF.
REPLY_NUM=""
prompt_number() {
    local prompt_text="$1"
    local min="$2"
    local max="$3"
    local allow_zero="${4:-1}"
    local default_val="${5:-}"
    local input=""

    while true; do
        printf "%s" "${C_BOLD}${prompt_text}${C_RESET}"
        if ! IFS= read -r input; then
            echo ""
            return 1
        fi
        input="${input#"${input%%[![:space:]]*}"}"
        input="${input%"${input##*[![:space:]]}"}"

        if [[ -z "$input" && -n "$default_val" ]]; then
            REPLY_NUM="$default_val"
            return 0
        fi

        if [[ "$input" =~ ^[0-9]+$ ]]; then
            local num=$((10#$input))
            if (( allow_zero == 1 && num == 0 )); then
                REPLY_NUM="0"
                return 0
            fi
            if (( num >= min && num <= max )); then
                REPLY_NUM="$num"
                return 0
            fi
        fi

        if (( allow_zero == 1 )); then
            print_error "Opção inválida '${input}'. Escolha um número entre ${min} e ${max} (ou 0)."
        else
            print_error "Opção inválida '${input}'. Escolha um número entre ${min} e ${max}."
        fi
    done
}

# Formata um comando (array) com escape seguro para exibição
format_cmd() {
    local out=""
    local arg
    for arg in "$@"; do
        out+="$(printf '%q ' "$arg")"
    done
    printf '%s' "${out% }"
}

# Converte duração humana (ex.: 90, 30s, 45m, 1h30m, 1.5h, 01:30:00, 15:00) em segundos.
# Retorna 0 e imprime os segundos; retorna 1 se inválida ou <= 0.
parse_duration_to_seconds() {
    local raw="$1"
    local s="${raw//[[:space:]]/}"
    s="${s/,/.}"

    if [[ -z "$s" ]]; then
        return 1
    fi

    # Formato HH:MM:SS ou MM:SS
    if [[ "$s" =~ ^([0-9]+):([0-9]{1,2}):([0-9]{1,2}(\.[0-9]+)?)$ ]]; then
        LC_NUMERIC=C awk -v h="${BASH_REMATCH[1]}" -v m="${BASH_REMATCH[2]}" -v sec="${BASH_REMATCH[3]}" '
            BEGIN {
                hn = h + 0; mn = m + 0; sn = sec + 0.0
                if (mn >= 60 || sn >= 60.0) exit 1
                total = (hn * 3600.0) + (mn * 60.0) + sn
                if (total <= 0) exit 1
                if (total == int(total)) printf "%d", total
                else printf "%.3f", total
            }
        '
        return $?
    elif [[ "$s" =~ ^([0-9]+):([0-9]{1,2}(\.[0-9]+)?)$ ]]; then
        LC_NUMERIC=C awk -v m="${BASH_REMATCH[1]}" -v sec="${BASH_REMATCH[2]}" '
            BEGIN {
                mn = m + 0; sn = sec + 0.0
                if (sn >= 60.0) exit 1
                total = (mn * 60.0) + sn
                if (total <= 0) exit 1
                if (total == int(total)) printf "%d", total
                else printf "%.3f", total
            }
        '
        return $?
    fi

    # Número puro (segundos)
    if [[ "$s" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        LC_NUMERIC=C awk -v v="$s" '
            BEGIN {
                vn = v + 0.0
                if (vn <= 0) exit 1
                if (vn == int(vn)) printf "%d", vn
                else printf "%.3f", vn
            }
        '
        return $?
    fi

    # Combinação de sufixos h/m/s (ex.: 1h30m, 45m, 1.5h, 2h15m10s)
    local lower="${s,,}"
    if [[ "$lower" =~ ^(([0-9]+(\.[0-9]+)?)h)?(([0-9]+(\.[0-9]+)?)m)?(([0-9]+(\.[0-9]+)?)s)?$ ]]; then
        local h="${BASH_REMATCH[2]:-0}"
        local m="${BASH_REMATCH[5]:-0}"
        local sec="${BASH_REMATCH[8]:-0}"
        LC_NUMERIC=C awk -v h="$h" -v m="$m" -v sec="$sec" '
            BEGIN {
                total = (h * 3600.0) + (m * 60.0) + sec
                if (total <= 0) exit 1
                if (total == int(total)) printf "%d", total
                else printf "%.3f", total
            }
        '
        return $?
    fi

    return 1
}

# Converte offset de áudio (ex.: +150ms, -100ms, 0.2, -0.5s) em segundos decimais.
parse_offset_to_seconds() {
    local raw="$1"
    local s="${raw//[[:space:]]/}"
    s="${s/,/.}"

    if [[ -z "$s" ]]; then
        return 1
    fi

    local lower="${s,,}"
    if [[ "$lower" =~ ^([+-]?[0-9]+(\.[0-9]+)?)ms$ ]]; then
        LC_NUMERIC=C awk -v v="${BASH_REMATCH[1]}" 'BEGIN { printf "%.3f", v / 1000.0 }'
        return 0
    elif [[ "$lower" =~ ^([+-]?[0-9]+(\.[0-9]+)?)s?$ ]]; then
        LC_NUMERIC=C awk -v v="${BASH_REMATCH[1]}" 'BEGIN { printf "%.3f", v + 0.0 }'
        return 0
    fi
    return 1
}

# Valida nome seguro para perfil de placa ou preset salvo
validate_safe_name() {
    local name="$1"
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$ ]]
}

# Valida e normaliza ganho de áudio (ex.: +6dB, -3dB, 1.5, 150%) -> "<valor_ffmpeg>|<is_boost>"
parse_audio_gain() {
    local raw="$1"
    local s="${raw//[[:space:]]/}"
    s="${s/,/.}"
    [[ -n "$s" ]] || return 1

    if [[ "$s" =~ ^([+-]?[0-9]+(\.[0-9]+)?)[dD][bB]$ ]]; then
        local db="${BASH_REMATCH[1]}"
        LC_NUMERIC=C awk -v d="$db" '
            BEGIN {
                dn = d + 0.0
                if (dn < -60.0 || dn > 40.0) exit 1
                boost = (dn > 0.01 ? 1 : 0)
                printf "%sdB|%d", (dn > 0 && substr(d,1,1) != "+" ? "+" d : d), boost
            }
        '
        return $?
    elif [[ "$s" =~ ^([0-9]+(\.[0-9]+)?)%$ ]]; then
        local pct="${BASH_REMATCH[1]}"
        LC_NUMERIC=C awk -v p="$pct" '
            BEGIN {
                pn = p + 0.0
                if (pn <= 0.0 || pn > 1000.0) exit 1
                f = pn / 100.0
                boost = (f > 1.001 ? 1 : 0)
                printf "%.3f|%d", f, boost
            }
        '
        return $?
    elif [[ "$s" =~ ^([0-9]+(\.[0-9]+)?)$ ]]; then
        local fac="${BASH_REMATCH[1]}"
        LC_NUMERIC=C awk -v f="$fac" '
            BEGIN {
                fn = f + 0.0
                if (fn <= 0.0 || fn > 10.0) exit 1
                boost = (fn > 1.001 ? 1 : 0)
                printf "%.3f|%d", fn, boost
            }
        '
        return $?
    fi
    return 1
}

# Valida e normaliza recorte (W:H, W:H:X:Y, WxH, WxH+X+Y) -> formato FFmpeg crop=W:H[:X:Y]
parse_crop_spec() {
    local raw="$1"
    local s="${raw//[[:space:]]/}"
    [[ -n "$s" ]] || return 1

    if [[ "$s" =~ ^([0-9]+):([0-9]+):([0-9]+):([0-9]+)$ ]]; then
        local w=$((10#${BASH_REMATCH[1]})) h=$((10#${BASH_REMATCH[2]})) x=$((10#${BASH_REMATCH[3]})) y=$((10#${BASH_REMATCH[4]}))
        (( w > 0 && h > 0 )) || return 1
        printf '%d:%d:%d:%d' "$w" "$h" "$x" "$y"
        return 0
    elif [[ "$s" =~ ^([0-9]+):([0-9]+)$ ]]; then
        local w=$((10#${BASH_REMATCH[1]})) h=$((10#${BASH_REMATCH[2]}))
        (( w > 0 && h > 0 )) || return 1
        printf '%d:%d' "$w" "$h"
        return 0
    elif [[ "$s" =~ ^([0-9]+)[xX]([0-9]+)\+([0-9]+)\+([0-9]+)$ ]]; then
        local w=$((10#${BASH_REMATCH[1]})) h=$((10#${BASH_REMATCH[2]})) x=$((10#${BASH_REMATCH[3]})) y=$((10#${BASH_REMATCH[4]}))
        (( w > 0 && h > 0 )) || return 1
        printf '%d:%d:%d:%d' "$w" "$h" "$x" "$y"
        return 0
    elif [[ "$s" =~ ^([0-9]+)[xX]([0-9]+)$ ]]; then
        local w=$((10#${BASH_REMATCH[1]})) h=$((10#${BASH_REMATCH[2]}))
        (( w > 0 && h > 0 )) || return 1
        printf '%d:%d' "$w" "$h"
        return 0
    fi
    return 1
}

# Valida proporção de exibição (DAR), ex.: 4:3, 16:9, 16:10, 1.333
parse_aspect_spec() {
    local raw="$1"
    local s="${raw//[[:space:]]/}"
    s="${s/,/.}"
    [[ -n "$s" ]] || return 1

    if [[ "$s" =~ ^([0-9]+):([0-9]+)$ ]]; then
        local a=$((10#${BASH_REMATCH[1]})) b=$((10#${BASH_REMATCH[2]}))
        (( a > 0 && b > 0 )) || return 1
        printf '%d:%d' "$a" "$b"
        return 0
    elif [[ "$s" =~ ^([0-9]+(\.[0-9]+)?)$ ]]; then
        LC_NUMERIC=C awk -v v="$s" 'BEGIN { if (v <= 0.1 || v > 10.0) exit 1; printf "%s", v }'
        return $?
    fi
    return 1
}

format_bytes_human() {
    local bytes="$1"
    LC_NUMERIC=C awk -v b="$bytes" '
        BEGIN {
            if (b >= 1099511627776) printf "%.2f TB", b / 1099511627776
            else if (b >= 1073741824) printf "%.1f GB", b / 1073741824
            else if (b >= 1048576) printf "%.1f MB", b / 1048576
            else if (b >= 1024) printf "%.1f KB", b / 1024
            else printf "%d B", b
        }
    '
}

format_duration_human() {
    local total_sec="$1"
    LC_NUMERIC=C awk -v s="$total_sec" '
        BEGIN {
            sec = int(s + 0.5)
            h = int(sec / 3600)
            m = int((sec % 3600) / 60)
            r = sec % 60
            if (h > 0) printf "%dh %02dmin", h, m
            else if (m > 0) printf "%dmin %02ds", m, r
            else printf "%ds", r
        }
    '
}

send_desktop_notification() {
    local title="$1"
    local body="$2"
    if command -v notify-send >/dev/null 2>&1 && [[ -n "${DISPLAY:-}" || -n "${WAYLAND_DISPLAY:-}" ]]; then
        notify-send -a "Gravador Ágil" "$title" "$body" 2>/dev/null || true
    fi
}

# ------------------------------------------------------------------------------
# Verificação de dependências e encoders
# ------------------------------------------------------------------------------
has_encoder() {
    local enc="$1"
    [[ -n "${AVAILABLE_ENCODERS[$enc]:-}" ]]
}

check_dependencies() {
    local -a missing_bins=()
    local -a missing_pkgs=()

    if ! command -v ffmpeg >/dev/null 2>&1; then
        missing_bins+=("ffmpeg")
        missing_pkgs+=("ffmpeg")
    fi
    if ! command -v ffplay >/dev/null 2>&1; then
        missing_bins+=("ffplay")
        missing_pkgs+=("ffmpeg")
    fi
    if ! command -v v4l2-ctl >/dev/null 2>&1; then
        missing_bins+=("v4l2-ctl")
        missing_pkgs+=("v4l-utils")
    fi
    if ! command -v udevadm >/dev/null 2>&1; then
        missing_bins+=("udevadm")
        missing_pkgs+=("systemd-udev")
    fi
    if ! command -v pactl >/dev/null 2>&1 && ! command -v arecord >/dev/null 2>&1; then
        missing_bins+=("pactl/arecord")
        missing_pkgs+=("pipewire-utils" "alsa-utils")
    fi

    if (( ${#missing_bins[@]} > 0 )); then
        print_error "Dependências obrigatórias ausentes: ${missing_bins[*]}"
        local unique_pkgs
        unique_pkgs="$(printf '%s\n' "${missing_pkgs[@]}" | sort -u | tr '\n' ' ')"
        echo "Instale no Fedora 44 com:" >&2
        echo "  sudo dnf install ${unique_pkgs}" >&2
        exit 1
    fi

    # Carrega encoders disponíveis no ffmpeg instalado
    local flags enc
    while read -r flags enc _; do
        if [[ "$flags" =~ ^[VA][F.][S.][X.][B.][D.]$ && -n "$enc" ]]; then
            AVAILABLE_ENCODERS["$enc"]=1
        fi
    done < <(ffmpeg -hide_banner -encoders 2>/dev/null)

    # Verifica encoders principais usados pelos presets
    local -a core_encoders=(libx264 libx265 libvpx-vp9 mpeg2video mjpeg aac libopus libmp3lame)
    local -a missing_core=()
    for enc in "${core_encoders[@]}"; do
        if ! has_encoder "$enc"; then
            missing_core+=("$enc")
        fi
    done

    if (( ${#missing_core[@]} > 0 )); then
        print_warn "Alguns encoders dos presets não estão presentes no ffmpeg atual: ${missing_core[*]}"
        print_warn "Se estiver usando 'ffmpeg-free' no Fedora, considere instalar o ffmpeg completo (RPM Fusion):"
        echo "  sudo dnf swap ffmpeg-free ffmpeg --allowerasing" >&2
    fi
}

# ------------------------------------------------------------------------------
# Aceleração por Hardware (NVENC / VA-API / Intel QSV) com teste seguro
# ------------------------------------------------------------------------------
codec_supports_hw() {
    case "$1" in
        h264|h265|av1|vp9|vp8|mpeg2|mjpeg) return 0 ;;
        *) return 1 ;;
    esac
}

hw_encoder_for() {
    local backend="$1"
    local codec="$2"
    case "${backend}:${codec}" in
        nvenc:h264)  echo "h264_nvenc" ;;
        nvenc:h265)  echo "hevc_nvenc" ;;
        nvenc:av1)   echo "av1_nvenc" ;;
        vaapi:h264)  echo "h264_vaapi" ;;
        vaapi:h265)  echo "hevc_vaapi" ;;
        vaapi:vp9)   echo "vp9_vaapi" ;;
        vaapi:vp8)   echo "vp8_vaapi" ;;
        vaapi:av1)   echo "av1_vaapi" ;;
        vaapi:mpeg2) echo "mpeg2_vaapi" ;;
        vaapi:mjpeg) echo "mjpeg_vaapi" ;;
        qsv:h264)    echo "h264_qsv" ;;
        qsv:h265)    echo "hevc_qsv" ;;
        qsv:vp9)     echo "vp9_qsv" ;;
        qsv:av1)     echo "av1_qsv" ;;
        qsv:mpeg2)   echo "mpeg2_qsv" ;;
        qsv:mjpeg)   echo "mjpeg_qsv" ;;
        *)           echo "" ;;
    esac
}

# Lê vendor/device PCI do renderD128 via sysfs (somente leitura, sem abrir o driver DRM)
get_dri_pci_ids() {
    local v_file="/sys/class/drm/renderD128/device/vendor"
    local d_file="/sys/class/drm/renderD128/device/device"
    [[ -r "$v_file" && -r "$d_file" ]] || return 1
    local vendor dev
    vendor="$(tr '[:upper:]' '[:lower:]' < "$v_file" 2>/dev/null | tr -d '[:space:]')"
    dev="$(tr '[:upper:]' '[:lower:]' < "$d_file" 2>/dev/null | tr -d '[:space:]')"
    [[ -n "$vendor" && -n "$dev" ]] || return 1
    printf '%s|%s\n' "$vendor" "$dev"
}

# GPUs Intel legadas (Gen 2–7.5: GMA, Ironlake, Sandy/Ivy Bridge, Haswell, Bay Trail)
# não suportam codificação moderna VA-API/QSV e podem travar o driver i915/X11 ao sondar.
is_legacy_intel_gpu() {
    local ids vendor dev
    ids="$(get_dri_pci_ids)" || return 1
    vendor="${ids%%|*}"
    dev="${ids#*|}"
    [[ "$vendor" == "0x8086" ]] || return 1

    case "$dev" in
        0x004*|0x010*|0x011*|0x012*|0x015*|0x016*|0x040*|0x041*|0x042*|0x0a0*|0x0a1*|0x0a2*|0x0d0*|0x0d1*|0x0d2*|0x0f3*|0x25*|0x27*|0x29*|0x2a*|0x2e*|0x35*)
            return 0
            ;;
    esac
    return 1
}

run_with_probe_timeout() {
    if command -v timeout >/dev/null 2>&1; then
        timeout -k 2 5 "$@"
    else
        "$@"
    fi
}

# Testa se o encoder de GPU realmente funciona no sistema (com timeout e proteção de driver)
probe_hw_encoder() {
    local backend="$1"
    local hw_enc="$2"

    [[ -z "$hw_enc" ]] && return 1
    has_encoder "$hw_enc" || return 1

    case "$backend" in
        nvenc)
            command -v nvidia-smi >/dev/null 2>&1 || return 1
            run_with_probe_timeout nvidia-smi -L >/dev/null 2>&1 || return 1
            {
                (
                    ulimit -c 0
                    run_with_probe_timeout ffmpeg -hide_banner -loglevel error \
                        -f lavfi -i testsrc=duration=0.1:size=320x240:rate=30 \
                        -pix_fmt yuv420p -c:v "$hw_enc" -f null -
                )
            } >/dev/null 2>&1
            return $?
            ;;
        vaapi)
            [[ -r /dev/dri/renderD128 ]] || return 1
            is_legacy_intel_gpu && return 1
            {
                (
                    ulimit -c 0
                    run_with_probe_timeout ffmpeg -hide_banner -loglevel error \
                        -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va \
                        -f lavfi -i testsrc=duration=0.1:size=320x240:rate=30 \
                        -vf 'format=nv12,hwupload' -c:v "$hw_enc" -f null -
                )
            } >/dev/null 2>&1
            return $?
            ;;
        qsv)
            [[ -r /dev/dri/renderD128 ]] || return 1
            local ids vendor
            ids="$(get_dri_pci_ids 2>/dev/null || true)"
            vendor="${ids%%|*}"
            [[ "$vendor" == "0x8086" ]] || return 1
            is_legacy_intel_gpu && return 1
            {
                (
                    ulimit -c 0
                    run_with_probe_timeout ffmpeg -hide_banner -loglevel error \
                        -init_hw_device qsv=hw:/dev/dri/renderD128 -filter_hw_device hw \
                        -f lavfi -i testsrc=duration=0.1:size=320x240:rate=30 \
                        -pix_fmt nv12 -c:v "$hw_enc" -f null -
                )
            } >/dev/null 2>&1
            return $?
            ;;
    esac
    return 1
}

resolve_hw_acceleration() {
    CFG_HW_ACTIVE=""

    if (( CFG_VIDEO_COPY == 1 )) || [[ "$CFG_HW_MODE" == "cpu" ]] || ! codec_supports_hw "$CFG_VCODEC_ID"; then
        return 0
    fi

    # Em --dry-run, nunca abrir /dev/dri ou sondar GPU ao vivo
    if (( CLI_DRY_RUN == 1 )); then
        print_info "Modo --dry-run: sondagem de GPU (${CFG_HW_MODE}) ignorada por segurança; exibindo comando em CPU (${CFG_VENCODER})."
        return 0
    fi

    local -a order=()
    if [[ "$CFG_HW_MODE" == "auto" ]]; then
        order=(nvenc vaapi qsv)
    else
        order=("$CFG_HW_MODE")
    fi

    local legacy_warned=0
    local backend hw_enc
    for backend in "${order[@]}"; do
        if [[ "$backend" == "vaapi" || "$backend" == "qsv" ]] && is_legacy_intel_gpu; then
            if (( legacy_warned == 0 )); then
                local ids dev_id
                ids="$(get_dri_pci_ids 2>/dev/null || true)"
                dev_id="${ids#*|}"
                print_warn "GPU Intel legada (${dev_id}) detectada via sysfs: sondagem VA-API/QSV ignorada para evitar travamento do driver gráfico/X11."
                legacy_warned=1
            fi
            continue
        fi

        hw_enc="$(hw_encoder_for "$backend" "$CFG_VCODEC_ID")"
        if [[ -n "$hw_enc" ]] && probe_hw_encoder "$backend" "$hw_enc"; then
            CFG_HW_ACTIVE="$backend"
            CFG_VENCODER="$hw_enc"
            CFG_VCODEC_NAME="${CFG_VCODEC_NAME} [GPU ${backend^^}]"
            print_ok "Aceleração por hardware ativada: ${hw_enc} (${backend^^})."
            return 0
        fi
    done

    print_warn "Aceleração por hardware (${CFG_HW_MODE}) indisponível para ${CFG_VCODEC_NAME} nesta GPU/driver. Usando CPU (${CFG_VENCODER})."
    return 0
}

# ------------------------------------------------------------------------------
# Perfil de Hardware (~/.config/gravagil/target.conf) e Detecção Automática
# ------------------------------------------------------------------------------
quote_conf_value() {
    local v="$1"
    v="${v//\'/\'\\\'\'}"
    printf "'%s'" "$v"
}

unquote_conf_value() {
    local v="$1"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    if [[ "$v" == \'*\' && ${#v} -ge 2 ]]; then
        v="${v:1:${#v}-2}"
        v="${v//\'\\\'\'/\'}"
    elif [[ "$v" == \"*\" && ${#v} -ge 2 ]]; then
        v="${v:1:${#v}-2}"
    fi
    printf '%s' "$v"
}

escape_ere() {
    printf '%s' "$1" | sed -e 's/[.[\*^$()+?{|}\\]/\\&/g'
}

is_uncompressed_input_fmt() {
    case "$1" in
        yuyv422|uyvy422|nv12|nv21|yuv420p|rgb24|bgr24|bgr0|rgb0|gray|p010le)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

describe_input_fmt() {
    case "$1" in
        yuyv422) echo "YUYV (yuyv422)|Sem compressão 4:2:2 (maior fidelidade de cor)" ;;
        mjpeg)   echo "MJPG (mjpeg)|Comprimido MJPEG na placa (menor banda USB)" ;;
        nv12)    echo "NV12 (nv12)|Semi-planar 4:2:0 sem compressão" ;;
        nv21)    echo "NV21 (nv21)|Semi-planar 4:2:0 sem compressão" ;;
        uyvy422) echo "UYVY (uyvy422)|Sem compressão 4:2:2 (maior fidelidade de cor)" ;;
        yuv420p) echo "YUV420 (yuv420p)|Planar 4:2:0 sem compressão" ;;
        h264)    echo "H.264 (h264)|Comprimido H.264 direto na placa" ;;
        rgb24)   echo "RGB24 (rgb24)|RGB 24-bit sem compressão" ;;
        bgr24)   echo "BGR24 (bgr24)|BGR 24-bit sem compressão" ;;
        bgr0)    echo "BGR0 (bgr0)|BGR 32-bit sem compressão" ;;
        rgb0)    echo "RGB0 (rgb0)|RGB 32-bit sem compressão" ;;
        p010le)  echo "P010 (p010le)|10-bit 4:2:0 sem compressão" ;;
        gray)    echo "GREY (gray)|Escala de cinza sem compressão" ;;
        *)       echo "${1^^} (${1})|Formato nativo da placa" ;;
    esac
}

describe_resolution() {
    local res="$1"
    case "$res" in
        3840x2160) echo "4K UHD (16:9)" ;;
        2560x1440) echo "QHD 2K (16:9)" ;;
        1920x1080) echo "Full HD (16:9)" ;;
        1600x1200) echo "UXGA (4:3)" ;;
        1440x900)  echo "WXGA+ (16:10)" ;;
        1366x768)  echo "WXGA (16:9)" ;;
        1360x768)  echo "WXGA (16:9)" ;;
        1280x1024) echo "SXGA (5:4)" ;;
        1280x960)  echo "SXGA- (4:3)" ;;
        1280x800)  echo "WXGA (16:10)" ;;
        1280x720)  echo "HD (16:9)" ;;
        1024x768)  echo "XGA (4:3)" ;;
        960x540)   echo "qHD (16:9)" ;;
        854x480)   echo "FWVGA (16:9)" ;;
        800x600)   echo "SVGA (4:3)" ;;
        720x576)   echo "PAL SD" ;;
        720x480)   echo "NTSC SD" ;;
        640x480)   echo "VGA (4:3)" ;;
        640x360)   echo "nHD (16:9)" ;;
        320x240)   echo "QVGA (4:3)" ;;
        *)
            local w="${res%x*}" h="${res#*x}"
            if [[ "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ && "$h" -gt 0 ]]; then
                awk -v w="$w" -v h="$h" '
                    function gcd(a, b) { while (b != 0) { t = a % b; a = b; b = t } return a }
                    BEGIN { g = gcd(w, h); printf "Modo nativo (%d:%d)", w/g, h/g }
                '
            else
                echo "Modo nativo"
            fi
            ;;
    esac
}

target_has_input_fmt() {
    local want="$1" f
    for f in $TARGET_INPUT_FORMATS; do
        [[ "$f" == "$want" ]] && return 0
    done
    return 1
}

target_get_resolutions_for_fmt() {
    local want_fmt="$1"
    local entry fmt res _fps
    for entry in "${TARGET_MODES[@]}"; do
        IFS='|' read -r fmt res _fps <<< "$entry"
        [[ "$fmt" == "$want_fmt" && -n "$res" ]] && echo "$res"
    done
}

target_get_fps_csv_for_mode() {
    local want_fmt="$1"
    local want_res="$2"
    local entry fmt res fps_csv
    for entry in "${TARGET_MODES[@]}"; do
        IFS='|' read -r fmt res fps_csv <<< "$entry"
        if [[ "$fmt" == "$want_fmt" && "$res" == "$want_res" ]]; then
            echo "$fps_csv"
            return 0
        fi
    done
    return 1
}

target_mode_exists() {
    local want_fmt="$1" want_res="$2" want_fps="$3"
    local csv
    csv="$(target_get_fps_csv_for_mode "$want_fmt" "$want_res" 2>/dev/null || true)"
    [[ -n "$csv" ]] || return 1
    [[ ",${csv}," == *",${want_fps},"* ]]
}

pick_best_fps_for_mode() {
    local fmt="$1" res="$2" desired="${3:-30}"
    local csv
    csv="$(target_get_fps_csv_for_mode "$fmt" "$res" 2>/dev/null || true)"
    if [[ -z "$csv" ]]; then
        echo "$desired"
        return 0
    fi

    local -a fps_arr=()
    IFS=',' read -r -a fps_arr <<< "$csv"

    local f
    for f in "${fps_arr[@]}"; do
        [[ "$f" == "$desired" ]] && { echo "$f"; return 0; }
    done
    local cand
    for cand in 30 29.97 25 60 59.94 50 24 20 18 15 10; do
        for f in "${fps_arr[@]}"; do
            [[ "$f" == "$cand" ]] && { echo "$f"; return 0; }
        done
    done
    echo "${fps_arr[0]}"
}

pick_best_res_for_fmt() {
    local fmt="$1"
    local preferred="$2"
    local max_pixels="${3:-0}"
    local -a res_list=()
    local r
    while IFS= read -r r; do
        [[ -n "$r" ]] && res_list+=("$r")
    done < <(target_get_resolutions_for_fmt "$fmt")

    if (( ${#res_list[@]} == 0 )); then
        echo "$preferred"
        return 0
    fi

    for r in "${res_list[@]}"; do
        [[ "$r" == "$preferred" ]] && { echo "$r"; return 0; }
    done

    local best="" best_px=0 best_any="" best_any_px=0
    for r in "${res_list[@]}"; do
        local w="${r%x*}" h="${r#*x}"
        [[ "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || continue
        local px=$(( w * h ))
        if (( px > best_any_px )); then
            best_any_px="$px"
            best_any="$r"
        fi
        if (( max_pixels == 0 || px <= max_pixels )) && (( px > best_px )); then
            best_px="$px"
            best="$r"
        fi
    done

    if [[ -n "$best" ]]; then
        echo "$best"
    elif [[ -n "$best_any" ]]; then
        echo "$best_any"
    else
        echo "${res_list[0]}"
    fi
}

# Extrai vid|pid|manufacturer|product|usb_path subindo pelo sysfs a partir de device/
get_sysfs_usb_info() {
    local sys_node="$1"
    local dir
    dir="$(readlink -f "${sys_node}/device" 2>/dev/null || true)"
    while [[ -n "$dir" && "$dir" != "/" ]]; do
        if [[ -r "${dir}/idVendor" && -r "${dir}/idProduct" ]]; then
            local vid pid mfg prod usb_path
            vid="$(tr '[:upper:]' '[:lower:]' < "${dir}/idVendor" 2>/dev/null | tr -d '[:space:]')"
            pid="$(tr '[:upper:]' '[:lower:]' < "${dir}/idProduct" 2>/dev/null | tr -d '[:space:]')"
            mfg="$(tr -d '\r\n|' < "${dir}/manufacturer" 2>/dev/null || true)"
            prod="$(tr -d '\r\n|' < "${dir}/product" 2>/dev/null || true)"
            mfg="${mfg#"${mfg%%[![:space:]]*}"}"; mfg="${mfg%"${mfg##*[![:space:]]}"}"
            prod="${prod#"${prod%%[![:space:]]*}"}"; prod="${prod%"${prod##*[![:space:]]}"}"
            usb_path="$(basename "$dir")"
            printf '%s|%s|%s|%s|%s\n' "$vid" "$pid" "$mfg" "$prod" "$usb_path"
            return 0
        fi
        dir="$(dirname "$dir")"
    done
    return 1
}

# Consulta v4l2-ctl --list-formats-ext e emite linhas ordenadas: <ffmpeg_fmt>|<LxA>|<fps1,fps2,...>
parse_v4l2_formats_ext() {
    local dev="$1"
    v4l2-ctl --device "$dev" --list-formats-ext 2>/dev/null | LC_NUMERIC=C awk '
        function map_fourcc(fc) {
            if (fc == "YUYV") return "yuyv422"
            if (fc == "MJPG") return "mjpeg"
            if (fc == "NV12") return "nv12"
            if (fc == "NV21") return "nv21"
            if (fc == "UYVY") return "uyvy422"
            if (fc == "YU12" || fc == "YV12" || fc == "I420") return "yuv420p"
            if (fc == "H264") return "h264"
            if (fc == "RGB3" || fc == "RGB24") return "rgb24"
            if (fc == "BGR3" || fc == "BGR24") return "bgr24"
            if (fc == "XR24" || fc == "BGR4") return "bgr0"
            if (fc == "AB24" || fc == "RX24") return "rgb0"
            if (fc == "GREY") return "gray"
            if (fc == "P010") return "p010le"
            return ""
        }
        function fmt_rank(f) {
            if (f == "yuyv422") return 1
            if (f == "nv12") return 2
            if (f == "uyvy422") return 3
            if (f == "yuv420p") return 4
            if (f == "rgb24") return 5
            if (f == "bgr24") return 6
            if (f == "mjpeg") return 7
            if (f == "h264") return 8
            return 50
        }
        function norm_fps(val,    n, s) {
            n = val + 0.0
            if (n <= 0) return ""
            if (n - int(n + 0.5) < 0.02 && int(n + 0.5) - n < 0.02) {
                return sprintf("%d", int(n + 0.5))
            }
            s = sprintf("%.2f", n)
            sub(/0+$/, "", s)
            sub(/\.$/, "", s)
            return s
        }
        function add_mode(f, r,    key) {
            if (f == "" || r == "") return
            if (!(f in fmt_seen)) {
                fmt_seen[f] = 1
                fmt_list[++fmt_count] = f
            }
            key = f "|" r
            if (!(key in mode_seen)) {
                mode_seen[key] = 1
                res_count[f]++
                res_list[f, res_count[f]] = r
            }
        }
        function add_fps(f, r, fps_str,    key, fk) {
            if (f == "" || r == "" || fps_str == "") return
            add_mode(f, r)
            key = f "|" r
            fk = key "|" fps_str
            if (!(fk in fps_seen)) {
                fps_seen[fk] = 1
                fps_count[key]++
                fps_list[key, fps_count[key]] = fps_str
            }
        }
        function res_priority(r,    a, w, h) {
            if (r == "1920x1080") return 1
            if (r == "1280x720")  return 2
            if (r == "3840x2160") return 3
            return 10
        }
        function res_better(r1, r2,    p1, p2, a1, a2, area1, area2) {
            p1 = res_priority(r1); p2 = res_priority(r2)
            if (p1 != p2) return (p1 < p2)
            split(r1, a1, "x"); split(r2, a2, "x")
            area1 = (a1[1] + 0) * (a1[2] + 0)
            area2 = (a2[1] + 0) * (a2[2] + 0)
            if (area1 != area2) return (area1 > area2)
            return ((a1[1] + 0) > (a2[1] + 0))
        }
        BEGIN {
            std_res[1]="1920x1080"; std_res[2]="1280x720"; std_res[3]="3840x2160"
            std_res[4]="1600x1200"; std_res[5]="1280x1024"; std_res[6]="1024x768"
            std_res[7]="800x600"; std_res[8]="720x576"; std_res[9]="720x480"; std_res[10]="640x480"
            std_fps[1]=60; std_fps[2]=50; std_fps[3]=30; std_fps[4]=25; std_fps[5]=20; std_fps[6]=15; std_fps[7]=10
            cur_fmt = ""; cur_res = ""; step_res_n = 0
        }
        /\[[0-9]+\]:[[:space:]]*\x27[^\x27]+\x27/ {
            if (match($0, /\x27([^\x27]+)\x27/, m)) {
                cur_fmt = map_fourcc(m[1])
                cur_res = ""
                step_res_n = 0
            }
            next
        }
        cur_fmt != "" && /Size:[[:space:]]*Discrete[[:space:]]+[0-9]+x[0-9]+/ {
            if (match($0, /Discrete[[:space:]]+([0-9]+x[0-9]+)/, m)) {
                cur_res = m[1]
                step_res_n = 0
                add_mode(cur_fmt, cur_res)
            }
            next
        }
        cur_fmt != "" && /Size:[[:space:]]*Stepwise[[:space:]]+[0-9]+x[0-9]+[[:space:]]*-[[:space:]]*[0-9]+x[0-9]+/ {
            if (match($0, /Stepwise[[:space:]]+([0-9]+)x([0-9]+)[[:space:]]*-[[:space:]]*([0-9]+)x([0-9]+)/, m)) {
                minw=m[1]+0; minh=m[2]+0; maxw=m[3]+0; maxh=m[4]+0
                cur_res = ""
                step_res_n = 0
                for (i = 1; i <= 10; i++) {
                    split(std_res[i], sr, "x")
                    if (sr[1]+0 >= minw && sr[1]+0 <= maxw && sr[2]+0 >= minh && sr[2]+0 <= maxh) {
                        step_res[++step_res_n] = std_res[i]
                        add_mode(cur_fmt, std_res[i])
                    }
                }
                if (step_res_n == 0) {
                    step_res[++step_res_n] = maxw "x" maxh
                    add_mode(cur_fmt, maxw "x" maxh)
                }
            }
            next
        }
        cur_fmt != "" && /Interval:[[:space:]]*Discrete/ {
            if (match($0, /\(([0-9]+(\.[0-9]+)?)[[:space:]]*fps\)/, m)) {
                nf = norm_fps(m[1])
                if (cur_res != "") {
                    add_fps(cur_fmt, cur_res, nf)
                } else if (step_res_n > 0) {
                    for (i = 1; i <= step_res_n; i++) add_fps(cur_fmt, step_res[i], nf)
                }
            }
            next
        }
        cur_fmt != "" && /Interval:[[:space:]]*(Stepwise|Continuous)/ {
            if (match($0, /\(([0-9]+(\.[0-9]+)?)[[:space:]]*(fps[[:space:]]*)?-[[:space:]]*([0-9]+(\.[0-9]+)?)[[:space:]]*fps\)/, m)) {
                fmin = m[1] + 0.0; fmax = m[4] + 0.0
                if (fmin > fmax) { tmp = fmin; fmin = fmax; fmax = tmp }
                added = 0
                for (k = 1; k <= 7; k++) {
                    if (std_fps[k] >= fmin - 0.1 && std_fps[k] <= fmax + 0.1) {
                        nf = sprintf("%d", std_fps[k])
                        if (cur_res != "") add_fps(cur_fmt, cur_res, nf)
                        else for (i = 1; i <= step_res_n; i++) add_fps(cur_fmt, step_res[i], nf)
                        added = 1
                    }
                }
                if (!added) {
                    nf = norm_fps(fmax)
                    if (cur_res != "") add_fps(cur_fmt, cur_res, nf)
                    else for (i = 1; i <= step_res_n; i++) add_fps(cur_fmt, step_res[i], nf)
                }
            }
            next
        }
        END {
            # Ordena formatos
            for (i = 1; i <= fmt_count; i++) {
                for (j = i + 1; j <= fmt_count; j++) {
                    if (fmt_rank(fmt_list[j]) < fmt_rank(fmt_list[i])) {
                        t = fmt_list[i]; fmt_list[i] = fmt_list[j]; fmt_list[j] = t
                    }
                }
            }
            for (fi = 1; fi <= fmt_count; fi++) {
                f = fmt_list[fi]
                rc = res_count[f]
                for (i = 1; i <= rc; i++) {
                    for (j = i + 1; j <= rc; j++) {
                        if (res_better(res_list[f, j], res_list[f, i])) {
                            t = res_list[f, i]; res_list[f, i] = res_list[f, j]; res_list[f, j] = t
                        }
                    }
                }
                for (ri = 1; ri <= rc; ri++) {
                    r = res_list[f, ri]
                    key = f "|" r
                    fc = fps_count[key] + 0
                    if (fc == 0) {
                        print f "|" r "|30,25"
                        continue
                    }
                    for (i = 1; i <= fc; i++) {
                        for (j = i + 1; j <= fc; j++) {
                            if ((fps_list[key, j] + 0.0) > (fps_list[key, i] + 0.0)) {
                                t = fps_list[key, i]; fps_list[key, i] = fps_list[key, j]; fps_list[key, j] = t
                            }
                        }
                    }
                    csv = ""
                    for (i = 1; i <= fc; i++) {
                        csv = (csv == "" ? fps_list[key, i] : csv "," fps_list[key, i])
                    }
                    print f "|" r "|" csv
                }
            }
        }
    '
}

# Localiza fonte de áudio PipeWire/PulseAudio pelo VID:PID nos atributos do pactl
find_pw_source_by_vid_pid() {
    local want_vid="${1,,}"
    local want_pid="${2,,}"
    command -v pactl >/dev/null 2>&1 || return 1
    [[ -n "$want_vid" && -n "$want_pid" ]] || return 1

    pactl list sources 2>/dev/null | awk -v wv="$want_vid" -v wp="$want_pid" '
        function flush_src() {
            if (name != "" && name !~ /\.monitor$/ && vid == wv && pid == wp) {
                print name "|" spec
                exit
            }
        }
        /^Source #[0-9]+/ { flush_src(); name=""; vid=""; pid=""; spec=""; next }
        /^[[:space:]]*Name:[[:space:]]*/ { sub(/^[[:space:]]*Name:[[:space:]]*/, ""); name=$0; next }
        /^[[:space:]]*Sample Specification:[[:space:]]*/ { sub(/^[[:space:]]*Sample Specification:[[:space:]]*/, ""); spec=$0; next }
        /device\.vendor\.id[[:space:]]*=/ {
            if (match($0, /"([^"]+)"/, m)) { v=tolower(m[1]); sub(/^0x/, "", v); vid=v }
            next
        }
        /device\.product\.id[[:space:]]*=/ {
            if (match($0, /"([^"]+)"/, m)) { p=tolower(m[1]); sub(/^0x/, "", p); pid=p }
            next
        }
        END { flush_src() }
    '
}

# Localiza placa ALSA (card,dev) pelo VID:PID no sysfs /sys/class/sound/card*
find_alsa_card_by_vid_pid() {
    local want_vid="${1,,}"
    local want_pid="${2,,}"
    [[ -n "$want_vid" && -n "$want_pid" ]] || return 1

    local -a cards=()
    shopt -s nullglob
    cards=(/sys/class/sound/card*)
    shopt -u nullglob

    local c card_num usb_info vid pid dev_num
    for c in "${cards[@]}"; do
        [[ -d "${c}/device" ]] || continue
        card_num="$(basename "$c")"
        [[ "$card_num" =~ ^card([0-9]+)$ ]] || continue
        card_num="${BASH_REMATCH[1]}"
        usb_info="$(get_sysfs_usb_info "$c" 2>/dev/null || true)"
        [[ -n "$usb_info" ]] || continue
        IFS='|' read -r vid pid _ _ _ <<< "$usb_info"
        if [[ "$vid" == "$want_vid" && "$pid" == "$want_pid" ]]; then
            dev_num="0"
            if command -v arecord >/dev/null 2>&1; then
                local found_dev
                found_dev="$(arecord -l 2>/dev/null | awk -v cn="$card_num" '
                    $0 ~ "^card " cn ":" {
                        if (match($0, /device ([0-9]+):/, d)) { print d[1]; exit }
                    }
                ')"
                if [[ -n "$found_dev" ]]; then
                    dev_num="$found_dev"
                else
                    # Placa USB de áudio existe, mas sem subdispositivo de captura
                    continue
                fi
            fi
            printf '%s|%s\n' "$card_num" "$dev_num"
            return 0
        fi
    done
    return 1
}

detect_audio_capabilities_for_usb() {
    local vid="$1" pid="$2" mfg="$3" prod="$4"

    TARGET_HAS_AUDIO="0"
    TARGET_AUDIO_PW_SOURCE=""
    TARGET_AUDIO_PW_MATCH=""
    TARGET_AUDIO_ALSA_MATCH=""
    TARGET_AUDIO_SAMPLE_RATE="48000"
    TARGET_AUDIO_SAMPLE_RATES="48000"
    TARGET_AUDIO_BITS="16"
    TARGET_AUDIO_CHANNELS="2"

    # Monta padrões de fallback baseados em fabricante/produto
    local -a pw_tokens=() alsa_tokens=()
    local mfg_clean prod_clean
    mfg_clean="$(printf '%s' "$mfg" | tr ' ' '_' | sed -e 's/[^A-Za-z0-9_-]//g')"
    prod_clean="$(printf '%s' "$prod" | tr ' ' '_' | sed -e 's/[^A-Za-z0-9_-]//g')"
    [[ ${#mfg_clean} -ge 3 ]] && pw_tokens+=("$(escape_ere "$mfg_clean")")
    [[ ${#prod_clean} -ge 3 ]] && pw_tokens+=("$(escape_ere "$prod_clean")")
    [[ ${#prod} -ge 3 ]] && alsa_tokens+=("$(escape_ere "$prod")")
    [[ ${#mfg} -ge 3 ]] && alsa_tokens+=("$(escape_ere "$mfg")")

    local pw_info pw_name pw_spec
    pw_info="$(find_pw_source_by_vid_pid "$vid" "$pid" 2>/dev/null || true)"
    if [[ -n "$pw_info" ]]; then
        IFS='|' read -r pw_name pw_spec <<< "$pw_info"
        TARGET_HAS_AUDIO="1"
        TARGET_AUDIO_PW_SOURCE="$pw_name"
        if [[ "$pw_spec" =~ ([0-9]+)Hz ]]; then
            TARGET_AUDIO_SAMPLE_RATE="${BASH_REMATCH[1]}"
            TARGET_AUDIO_SAMPLE_RATES="${BASH_REMATCH[1]}"
        fi
        if [[ "$pw_spec" =~ ([0-9]+)ch ]]; then
            TARGET_AUDIO_CHANNELS="${BASH_REMATCH[1]}"
        fi
        if [[ "$pw_spec" =~ [su]([0-9]+)(le|be) ]]; then
            TARGET_AUDIO_BITS="${BASH_REMATCH[1]}"
        fi
    elif command -v pactl >/dev/null 2>&1 && (( ${#pw_tokens[@]} > 0 )); then
        local pw_pat
        pw_pat="$(printf '%s\n' "${pw_tokens[@]}" | awk '!seen[$0]++' | paste -sd'|' -)"
        pw_name="$(
            pactl list short sources 2>/dev/null | awk -v pat="${pw_pat,,}" '
                $2 !~ /\.monitor$/ && tolower($2) ~ pat {
                    print $2
                    exit
                }
            '
        )"
        if [[ -n "$pw_name" ]]; then
            TARGET_HAS_AUDIO="1"
            TARGET_AUDIO_PW_SOURCE="$pw_name"
        fi
    fi

    local alsa_info card_num dev_num
    alsa_info="$(find_alsa_card_by_vid_pid "$vid" "$pid" 2>/dev/null || true)"
    if [[ -n "$alsa_info" ]]; then
        IFS='|' read -r card_num dev_num <<< "$alsa_info"
        TARGET_HAS_AUDIO="1"

        local stream_file="/proc/asound/card${card_num}/stream0"
        if [[ -r "$stream_file" ]]; then
            local cap_info rates_csv ch bits
            cap_info="$(awk '
                /^Capture:/ { in_cap=1; next }
                /^(Playback|Feedback):/ { in_cap=0; next }
                in_cap && /Channels:/ && ch=="" { if (match($0, /([0-9]+)/, m)) ch=m[1] }
                in_cap && /Bits:/ && bits=="" { if (match($0, /([0-9]+)/, m)) bits=m[1] }
                in_cap && /Rates:/ && rates=="" {
                    sub(/^.*Rates:[[:space:]]*/, "")
                    gsub(/[[:space:]]+/, "")
                    rates=$0
                }
                END { printf "%s|%s|%s\n", rates, bits, ch }
            ' "$stream_file" 2>/dev/null || true)"
            IFS='|' read -r rates_csv bits ch <<< "$cap_info"
            if [[ -n "$rates_csv" ]]; then
                # Normaliza taxas contínuas (ex.: "8000 - 48000 (continuous)") ou lista separada por vírgula
                if [[ "$rates_csv" =~ ([0-9]+)-([0-9]+) ]]; then
                    local rmin="${BASH_REMATCH[1]}" rmax="${BASH_REMATCH[2]}"
                    local -a r_avail=()
                    local rc
                    for rc in 48000 44100 32000; do
                        if (( rc >= rmin && rc <= rmax )); then
                            r_avail+=("$rc")
                        fi
                    done
                    if (( ${#r_avail[@]} > 0 )); then
                        TARGET_AUDIO_SAMPLE_RATES="$(IFS=','; echo "${r_avail[*]}")"
                        TARGET_AUDIO_SAMPLE_RATE="${r_avail[0]}"
                    else
                        TARGET_AUDIO_SAMPLE_RATES="$rmax"
                        TARGET_AUDIO_SAMPLE_RATE="$rmax"
                    fi
                else
                    local clean_rates
                    clean_rates="$(printf '%s' "$rates_csv" | tr ',' '\n' | grep -E '^[0-9]+$' | sort -rn -u | paste -sd, -)"
                    if [[ -n "$clean_rates" ]]; then
                        TARGET_AUDIO_SAMPLE_RATES="$clean_rates"
                        if [[ ",${clean_rates}," == *",48000,"* ]]; then
                            TARGET_AUDIO_SAMPLE_RATE="48000"
                        else
                            TARGET_AUDIO_SAMPLE_RATE="${clean_rates%%,*}"
                        fi
                    fi
                fi
            fi
            [[ "$bits" =~ ^[0-9]+$ ]] && TARGET_AUDIO_BITS="$bits"
            [[ "$ch" =~ ^[0-9]+$ ]] && TARGET_AUDIO_CHANNELS="$ch"
        fi

        if command -v arecord >/dev/null 2>&1; then
            local card_label
            card_label="$(arecord -l 2>/dev/null | awk -v cn="$card_num" '
                $0 ~ "^card " cn ":" {
                    if (match($0, /\[([^\]]+)\]/, m)) { print m[1]; exit }
                }
            ')"
            if [[ -n "$card_label" && ${#card_label} -ge 3 ]]; then
                alsa_tokens=("$(escape_ere "$card_label")" "${alsa_tokens[@]}")
            fi
        fi
    fi

    if (( ${#pw_tokens[@]} > 0 )); then
        TARGET_AUDIO_PW_MATCH="$(printf '%s\n' "${pw_tokens[@]}" | awk '!seen[$0]++' | paste -sd'|' -)"
    fi
    if (( ${#alsa_tokens[@]} > 0 )); then
        TARGET_AUDIO_ALSA_MATCH="$(printf '%s\n' "${alsa_tokens[@]}" | awk '!seen[$0]++' | paste -sd'|' -)"
    fi
}

compute_target_defaults_from_modes() {
    local -a fmts=()
    local entry fmt res fps_csv
    for entry in "${TARGET_MODES[@]}"; do
        IFS='|' read -r fmt res fps_csv <<< "$entry"
        [[ -z "$fmt" ]] && continue
        local exists=0 existing
        for existing in "${fmts[@]}"; do
            [[ "$existing" == "$fmt" ]] && { exists=1; break; }
        done
        (( exists == 0 )) && fmts+=("$fmt")
    done

    TARGET_INPUT_FORMATS="${fmts[*]}"

    # Escolhe formato padrão de gravação: prefere sem compressão se atingir >= 24fps em boa resolução;
    # caso contrário (ex.: USB 2.0 com YUYV a 5fps e MJPG a 30fps), prefere mjpeg.
    local best_uncomp="" best_uncomp_fps=0
    local f
    for f in "${fmts[@]}"; do
        if is_uncompressed_input_fmt "$f"; then
            local top_res top_fps
            top_res="$(pick_best_res_for_fmt "$f" "1920x1080" 2073600)"
            top_fps="$(pick_best_fps_for_mode "$f" "$top_res" 30)"
            local top_fps_int="${top_fps%%.*}"
            if [[ "$top_fps_int" =~ ^[0-9]+$ ]] && (( top_fps_int >= 24 )); then
                best_uncomp="$f"
                best_uncomp_fps="$top_fps_int"
                break
            elif [[ -z "$best_uncomp" ]]; then
                best_uncomp="$f"
                best_uncomp_fps="${top_fps_int:-0}"
            fi
        fi
    done

    if [[ -n "$best_uncomp" ]] && (( best_uncomp_fps >= 24 )); then
        TARGET_DEFAULT_INPUT_FMT="$best_uncomp"
    elif target_has_input_fmt "mjpeg"; then
        TARGET_DEFAULT_INPUT_FMT="mjpeg"
    elif [[ -n "$best_uncomp" ]]; then
        TARGET_DEFAULT_INPUT_FMT="$best_uncomp"
    else
        TARGET_DEFAULT_INPUT_FMT="${fmts[0]:-yuyv422}"
    fi

    # Preview: prefere mjpeg (copy leve), senão usa o formato padrão
    if target_has_input_fmt "mjpeg"; then
        TARGET_PREVIEW_INPUT_FMT="mjpeg"
    else
        TARGET_PREVIEW_INPUT_FMT="$TARGET_DEFAULT_INPUT_FMT"
    fi

    # Resoluções e FPS padrão para presets e preview
    TARGET_PRESET_FHD_RES="$(pick_best_res_for_fmt "$TARGET_DEFAULT_INPUT_FMT" "1920x1080" 2073600)"
    TARGET_PRESET_HD_RES="$(pick_best_res_for_fmt "$TARGET_DEFAULT_INPUT_FMT" "1280x720" 921600)"
    TARGET_PRESET_FPS="$(pick_best_fps_for_mode "$TARGET_DEFAULT_INPUT_FMT" "$TARGET_PRESET_FHD_RES" 30)"

    TARGET_PREVIEW_RES="$(pick_best_res_for_fmt "$TARGET_PREVIEW_INPUT_FMT" "1920x1080" 2073600)"
    TARGET_PREVIEW_FPS="$(pick_best_fps_for_mode "$TARGET_PREVIEW_INPUT_FMT" "$TARGET_PREVIEW_RES" 30)"
}

save_target_config() {
    local parent_dir
    parent_dir="$(dirname -- "$TARGET_CONFIG_FILE")"
    mkdir -p -- "$parent_dir" 2>/dev/null || {
        print_error "Não foi possível criar o diretório de configuração: ${parent_dir}"
        return 1
    }

    local tmp_file="${TARGET_CONFIG_FILE}.tmp.$$"
    {
        echo "# =============================================================================="
        echo "# Perfil de hardware da placa de captura — gerado por: gravagil.sh --detect"
        echo "# Você pode editar este arquivo manualmente ou regerá-lo com: gravagil.sh --detect"
        echo "# =============================================================================="
        echo ""
        echo "# Identificação USB da placa de captura"
        echo "TARGET_NAME=$(quote_conf_value "$TARGET_NAME")"
        echo "TARGET_VID=$(quote_conf_value "$TARGET_VID")"
        echo "TARGET_PID=$(quote_conf_value "$TARGET_PID")"
        echo ""
        echo "# Formatos de entrada V4L2 suportados (nomes do ffmpeg -input_format)"
        echo "TARGET_INPUT_FORMATS=$(quote_conf_value "$TARGET_INPUT_FORMATS")"
        echo "TARGET_DEFAULT_INPUT_FMT=$(quote_conf_value "$TARGET_DEFAULT_INPUT_FMT")"
        echo "TARGET_PREVIEW_INPUT_FMT=$(quote_conf_value "$TARGET_PREVIEW_INPUT_FMT")"
        echo ""
        echo "# Modos padrão utilizados nos Presets e no Preview ao vivo"
        echo "TARGET_PRESET_FHD_RES=$(quote_conf_value "$TARGET_PRESET_FHD_RES")"
        echo "TARGET_PRESET_HD_RES=$(quote_conf_value "$TARGET_PRESET_HD_RES")"
        echo "TARGET_PRESET_FPS=$(quote_conf_value "$TARGET_PRESET_FPS")"
        echo "TARGET_PREVIEW_RES=$(quote_conf_value "$TARGET_PREVIEW_RES")"
        echo "TARGET_PREVIEW_FPS=$(quote_conf_value "$TARGET_PREVIEW_FPS")"
        echo ""
        echo "# Áudio integrado da placa (0 = sem áudio integrado, 1 = com áudio)"
        echo "# TARGET_AUDIO_PW_SOURCE (opcional): fonte exata no PipeWire; se vazia ou ausente"
        echo "# (ex.: mudou de porta USB), o script faz fallback automático por VID:PID / padrão / ALSA."
        echo "TARGET_HAS_AUDIO=$(quote_conf_value "$TARGET_HAS_AUDIO")"
        echo "TARGET_AUDIO_PW_SOURCE=$(quote_conf_value "$TARGET_AUDIO_PW_SOURCE")"
        echo "TARGET_AUDIO_PW_MATCH=$(quote_conf_value "$TARGET_AUDIO_PW_MATCH")"
        echo "TARGET_AUDIO_ALSA_MATCH=$(quote_conf_value "$TARGET_AUDIO_ALSA_MATCH")"
        echo "TARGET_AUDIO_SAMPLE_RATE=$(quote_conf_value "$TARGET_AUDIO_SAMPLE_RATE")"
        echo "TARGET_AUDIO_SAMPLE_RATES=$(quote_conf_value "$TARGET_AUDIO_SAMPLE_RATES")"
        echo "TARGET_AUDIO_BITS=$(quote_conf_value "$TARGET_AUDIO_BITS")"
        echo "TARGET_AUDIO_CHANNELS=$(quote_conf_value "$TARGET_AUDIO_CHANNELS")"
        echo ""
        echo "# Matriz de modos suportados: <input_format>|<LxA>|<fps1,fps2,...>"
        local entry
        for entry in "${TARGET_MODES[@]}"; do
            echo "TARGET_MODE=$(quote_conf_value "$entry")"
        done
    } > "$tmp_file" && mv -f -- "$tmp_file" "$TARGET_CONFIG_FILE" || {
        rm -f -- "$tmp_file" 2>/dev/null || true
        print_error "Falha ao gravar arquivo de configuração: ${TARGET_CONFIG_FILE}"
        return 1
    }
}

load_target_config() {
    [[ -r "$TARGET_CONFIG_FILE" ]] || return 1

    TARGET_NAME=""
    TARGET_VID=""
    TARGET_PID=""
    TARGET_INPUT_FORMATS=""
    TARGET_DEFAULT_INPUT_FMT=""
    TARGET_PREVIEW_INPUT_FMT=""
    TARGET_PRESET_FHD_RES=""
    TARGET_PRESET_HD_RES=""
    TARGET_PRESET_FPS=""
    TARGET_PREVIEW_RES=""
    TARGET_PREVIEW_FPS=""
    TARGET_HAS_AUDIO="1"
    TARGET_AUDIO_PW_SOURCE=""
    TARGET_AUDIO_PW_MATCH=""
    TARGET_AUDIO_ALSA_MATCH=""
    TARGET_AUDIO_SAMPLE_RATE="48000"
    TARGET_AUDIO_SAMPLE_RATES="48000"
    TARGET_AUDIO_BITS="16"
    TARGET_AUDIO_CHANNELS="2"
    TARGET_MODES=()

    local line key raw_val val
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        raw_val="${line#*=}"
        val="$(unquote_conf_value "$raw_val")"

        case "$key" in
            TARGET_NAME)               TARGET_NAME="$val" ;;
            TARGET_VID)                TARGET_VID="${val,,}" ;;
            TARGET_PID)                TARGET_PID="${val,,}" ;;
            TARGET_INPUT_FORMATS)      TARGET_INPUT_FORMATS="$val" ;;
            TARGET_DEFAULT_INPUT_FMT)  TARGET_DEFAULT_INPUT_FMT="$val" ;;
            TARGET_PREVIEW_INPUT_FMT)  TARGET_PREVIEW_INPUT_FMT="$val" ;;
            TARGET_PRESET_FHD_RES)     TARGET_PRESET_FHD_RES="$val" ;;
            TARGET_PRESET_HD_RES)      TARGET_PRESET_HD_RES="$val" ;;
            TARGET_PRESET_FPS)         TARGET_PRESET_FPS="$val" ;;
            TARGET_PREVIEW_RES)        TARGET_PREVIEW_RES="$val" ;;
            TARGET_PREVIEW_FPS)        TARGET_PREVIEW_FPS="$val" ;;
            TARGET_HAS_AUDIO)          TARGET_HAS_AUDIO="$val" ;;
            TARGET_AUDIO_PW_SOURCE)    TARGET_AUDIO_PW_SOURCE="$val" ;;
            TARGET_AUDIO_PW_MATCH)     TARGET_AUDIO_PW_MATCH="$val" ;;
            TARGET_AUDIO_ALSA_MATCH)   TARGET_AUDIO_ALSA_MATCH="$val" ;;
            TARGET_AUDIO_SAMPLE_RATE)  TARGET_AUDIO_SAMPLE_RATE="$val" ;;
            TARGET_AUDIO_SAMPLE_RATES) TARGET_AUDIO_SAMPLE_RATES="$val" ;;
            TARGET_AUDIO_BITS)         TARGET_AUDIO_BITS="$val" ;;
            TARGET_AUDIO_CHANNELS)     TARGET_AUDIO_CHANNELS="$val" ;;
            TARGET_MODE)               [[ -n "$val" ]] && TARGET_MODES+=("$val") ;;
        esac
    done < "$TARGET_CONFIG_FILE"

    [[ -n "$TARGET_VID" && -n "$TARGET_PID" && ${#TARGET_MODES[@]} -gt 0 ]] || return 1

    # Completa defaults caso o usuário tenha omitido algum campo ao editar manualmente
    if [[ -z "$TARGET_INPUT_FORMATS" || -z "$TARGET_DEFAULT_INPUT_FMT" || -z "$TARGET_PRESET_FHD_RES" ]]; then
        local saved_def="$TARGET_DEFAULT_INPUT_FMT" saved_prev="$TARGET_PREVIEW_INPUT_FMT"
        local saved_fhd="$TARGET_PRESET_FHD_RES" saved_hd="$TARGET_PRESET_HD_RES"
        local saved_fps="$TARGET_PRESET_FPS" saved_pres="$TARGET_PREVIEW_RES" saved_pfps="$TARGET_PREVIEW_FPS"
        compute_target_defaults_from_modes
        [[ -n "$saved_def" ]] && TARGET_DEFAULT_INPUT_FMT="$saved_def"
        [[ -n "$saved_prev" ]] && TARGET_PREVIEW_INPUT_FMT="$saved_prev"
        [[ -n "$saved_fhd" ]] && TARGET_PRESET_FHD_RES="$saved_fhd"
        [[ -n "$saved_hd" ]] && TARGET_PRESET_HD_RES="$saved_hd"
        [[ -n "$saved_fps" ]] && TARGET_PRESET_FPS="$saved_fps"
        [[ -n "$saved_pres" ]] && TARGET_PREVIEW_RES="$saved_pres"
        [[ -n "$saved_pfps" ]] && TARGET_PREVIEW_FPS="$saved_pfps"
    fi
    [[ -n "$TARGET_NAME" ]] || TARGET_NAME="Placa USB (${TARGET_VID}:${TARGET_PID})"
    [[ -n "$TARGET_PREVIEW_INPUT_FMT" ]] || TARGET_PREVIEW_INPUT_FMT="$TARGET_DEFAULT_INPUT_FMT"
    [[ -n "$TARGET_PRESET_HD_RES" ]] || TARGET_PRESET_HD_RES="$TARGET_PRESET_FHD_RES"
    [[ -n "$TARGET_PRESET_FPS" ]] || TARGET_PRESET_FPS="30"
    [[ -n "$TARGET_PREVIEW_RES" ]] || TARGET_PREVIEW_RES="$TARGET_PRESET_FHD_RES"
    [[ -n "$TARGET_PREVIEW_FPS" ]] || TARGET_PREVIEW_FPS="$TARGET_PRESET_FPS"
    [[ -n "$TARGET_AUDIO_SAMPLE_RATE" ]] || TARGET_AUDIO_SAMPLE_RATE="48000"
    [[ -n "$TARGET_AUDIO_SAMPLE_RATES" ]] || TARGET_AUDIO_SAMPLE_RATES="$TARGET_AUDIO_SAMPLE_RATE"
    [[ -n "$TARGET_AUDIO_BITS" ]] || TARGET_AUDIO_BITS="16"
    [[ -n "$TARGET_AUDIO_CHANNELS" ]] || TARGET_AUDIO_CHANNELS="2"
    return 0
}

print_target_profile_summary() {
    print_section "Perfil de Hardware Salvo (${TARGET_CONFIG_FILE})"
    echo "  Placa:       ${C_BOLD}${TARGET_NAME}${C_RESET} (${TARGET_VID}:${TARGET_PID})"
    echo "  Formatos:    ${TARGET_INPUT_FORMATS} ${C_DIM}(padrão: ${TARGET_DEFAULT_INPUT_FMT} | preview: ${TARGET_PREVIEW_INPUT_FMT})${C_RESET}"
    local f
    for f in $TARGET_INPUT_FORMATS; do
        local res_count
        res_count="$(target_get_resolutions_for_fmt "$f" | wc -l | tr -d '[:space:]')"
        echo "  Modos ${f}: ${res_count} resolução(ões) suportada(s)"
    done
    echo "  Presets:     ${TARGET_PRESET_FHD_RES} / ${TARGET_PRESET_HD_RES} @ ${TARGET_PRESET_FPS}fps"
    echo "  Preview:     ${TARGET_PREVIEW_RES} @ ${TARGET_PREVIEW_FPS}fps (${TARGET_PREVIEW_INPUT_FMT})"
    if [[ "$TARGET_HAS_AUDIO" == "1" ]]; then
        local ch_txt="${TARGET_AUDIO_CHANNELS}ch"
        [[ "$TARGET_AUDIO_CHANNELS" == "2" ]] && ch_txt="Estéreo (2ch)"
        [[ "$TARGET_AUDIO_CHANNELS" == "1" ]] && ch_txt="Mono (1ch)"
        echo "  Áudio:       Integrado — ${TARGET_AUDIO_SAMPLE_RATE} Hz (${TARGET_AUDIO_SAMPLE_RATES}), ${TARGET_AUDIO_BITS}-bit, ${ch_txt}"
        [[ -n "$TARGET_AUDIO_PW_SOURCE" ]] && echo "  PipeWire:    ${TARGET_AUDIO_PW_SOURCE}"
    else
        echo "  Áudio:       Nenhum áudio USB integrado detectado (pode editar target.conf se usar fonte externa)"
    fi
}

# Detecta placas de captura V4L2/USB conectadas e grava ~/.config/gravagil/target.conf
run_hardware_detection_wizard() {
    local mode="${1:-explicit}" # explicit (--detect) | auto (target.conf ausente)
    local prev_vid="" prev_pid=""
    if [[ -r "$TARGET_CONFIG_FILE" ]]; then
        prev_vid="$(awk -F= '$1=="TARGET_VID"{print $2; exit}' "$TARGET_CONFIG_FILE" 2>/dev/null || true)"
        prev_pid="$(awk -F= '$1=="TARGET_PID"{print $2; exit}' "$TARGET_CONFIG_FILE" 2>/dev/null || true)"
        prev_vid="$(unquote_conf_value "$prev_vid")"; prev_vid="${prev_vid,,}"
        prev_pid="$(unquote_conf_value "$prev_pid")"; prev_pid="${prev_pid,,}"
    fi

    print_section "Detecção de Hardware (Placas de Captura USB)"

    local -a video_nodes=()
    shopt -s nullglob
    video_nodes=(/sys/class/video4linux/video*)
    shopt -u nullglob

    if (( ${#video_nodes[@]} == 0 )); then
        print_error "Nenhum dispositivo /dev/video* encontrado no sistema."
        echo "Conecte sua placa de captura USB e execute '$(basename "$0") --detect' novamente." >&2
        [[ "$mode" == "menu" ]] && return 1
        exit 1
    fi

    local sorted_nodes
    sorted_nodes="$(printf '%s\n' "${video_nodes[@]}" | sort -V)"

    # Lista candidatos: score|dev|vid|pid|display_name|mfg|prod|has_audio|tag
    local -a candidates=()
    local -A seen_vidpid=()
    local sys_video dev usb_info vid pid mfg prod usb_path card_type disp_name has_aud score tag

    while IFS= read -r sys_video; do
        [[ -z "$sys_video" ]] && continue
        dev="/dev/$(basename "$sys_video")"
        [[ -e "$dev" && -r "$dev" ]] || continue
        is_video_capture_node "$dev" "$sys_video" || continue

        usb_info="$(get_sysfs_usb_info "$sys_video" 2>/dev/null || true)"
        vid=""; pid=""; mfg=""; prod=""; usb_path=""
        if [[ -n "$usb_info" ]]; then
            IFS='|' read -r vid pid mfg prod usb_path <<< "$usb_info"
        else
            local props
            props="$(udevadm info --query=property --name="$dev" 2>/dev/null || true)"
            vid="$(awk -F= '$1=="ID_VENDOR_ID"{print tolower($2)}' <<< "$props")"
            pid="$(awk -F= '$1=="ID_MODEL_ID"{print tolower($2)}' <<< "$props")"
        fi
        [[ -n "$vid" && -n "$pid" ]] || continue

        # Evita duplicar o mesmo dispositivo físico (ex.: múltiplos nós da mesma placa)
        local vp_key="${vid}:${pid}:${usb_path}"
        [[ -n "${seen_vidpid[$vp_key]:-}" ]] && continue
        seen_vidpid["$vp_key"]=1

        card_type="$(v4l2-ctl --device "$dev" --info 2>/dev/null | awk -F: '/Card type/{sub(/^[[:space:]]+/, "", $2); print $2; exit}' || true)"
        if [[ -n "$mfg" && -n "$prod" && "${prod,,}" != *"${mfg,,}"* ]]; then
            disp_name="${mfg} ${prod}"
        elif [[ -n "$prod" ]]; then
            disp_name="$prod"
        elif [[ -n "$card_type" ]]; then
            disp_name="$card_type"
        else
            disp_name="Dispositivo USB (${vid}:${pid})"
        fi

        has_aud=0
        if [[ -n "$(find_pw_source_by_vid_pid "$vid" "$pid" 2>/dev/null || true)" ]] || \
           [[ -n "$(find_alsa_card_by_vid_pid "$vid" "$pid" 2>/dev/null || true)" ]]; then
            has_aud=1
        fi

        score=0
        tag="Dispositivo V4L2"
        local lc_name="${disp_name,,} ${card_type,,}"
        if (( has_aud == 1 )); then
            score=$(( score + 10 ))
        fi
        if [[ "$lc_name" =~ (webcam|integrated|camera|facetime|chicony|azurewave|sonix|bison|quanta|realtek\ pc) ]]; then
            score=$(( score - 15 ))
            tag="Webcam"
        elif [[ "$lc_name" =~ (capture|captura|hdmi|usb3|macrosilicon|elgato|avermedia|ezcap|cam[[:space:]]?link|shadowcast|ms21|video) ]]; then
            score=$(( score + 15 ))
            tag="Placa de captura"
        fi

        candidates+=("${score}|${dev}|${vid}|${pid}|${disp_name}|${mfg}|${prod}|${has_aud}|${tag}")
    done <<< "$sorted_nodes"

    if (( ${#candidates[@]} == 0 )); then
        print_error "Nenhum dispositivo USB com capacidade 'Video Capture' acessível foi encontrado."
        echo "Verifique a conexão USB e se o usuário pertence ao grupo 'video'." >&2
        [[ "$mode" == "menu" ]] && return 1
        exit 1
    fi

    # Ordena candidatos do maior score para o menor
    local -a sorted_cands=()
    local line
    while IFS= read -r line; do
        [[ -n "$line" ]] && sorted_cands+=("$line")
    done < <(printf '%s\n' "${candidates[@]}" | sort -t'|' -k1,1nr)

    local chosen_idx=0
    if (( ${#sorted_cands[@]} == 1 )); then
        chosen_idx=0
        IFS='|' read -r _ dev vid pid disp_name _ _ _ _ <<< "${sorted_cands[0]}"
        print_info "Dispositivo detectado: ${C_BOLD}${disp_name}${C_RESET} (${vid}:${pid}) em ${dev}."
    else
        echo "  Foram encontrados ${#sorted_cands[@]} dispositivos de vídeo USB:"
        echo ""
        local idx=0 entry c_dev c_vid c_pid c_name c_aud c_tag
        for entry in "${sorted_cands[@]}"; do
            (( idx++ ))
            IFS='|' read -r _ c_dev c_vid c_pid c_name _ _ c_aud c_tag <<< "$entry"
            local badges=""
            (( idx == 1 )) && badges+=" ${C_GREEN}[Recomendado]${C_RESET}"
            [[ "$c_vid" == "$prev_vid" && "$c_pid" == "$prev_pid" ]] && badges+=" ${C_CYAN}[Atual]${C_RESET}"
            local aud_txt="sem áudio USB"
            (( c_aud == 1 )) && aud_txt="com áudio USB"
            printf "  %2d) %s (${C_BOLD}%s:%s${C_RESET}) — %s | %s, %s%s\n" \
                "$idx" "$c_name" "$c_vid" "$c_pid" "$c_dev" "$c_tag" "$aud_txt" "$badges"
        done
        if [[ "$mode" == "explicit" || "$mode" == "menu" ]]; then
            echo "   0) Cancelar"
        fi
        echo ""

        if [[ -t 0 ]]; then
            local allow_zero=0 prompt_txt="Escolha a placa de captura [Enter=1, 1-${idx}]: "
            if [[ "$mode" == "explicit" || "$mode" == "menu" ]]; then
                allow_zero=1
                prompt_txt="Escolha a placa de captura [Enter=1, 1-${idx}, 0=cancelar]: "
            fi
            if ! prompt_number "$prompt_txt" 1 "$idx" "$allow_zero" "1"; then
                [[ "$mode" == "menu" ]] && return 2
                exit 1
            fi
            if [[ "$REPLY_NUM" == "0" ]]; then
                print_info "Detecção cancelada."
                [[ "$mode" == "menu" ]] && return 2
                exit 0
            fi
            chosen_idx=$(( REPLY_NUM - 1 ))
        else
            chosen_idx=0
            print_info "Terminal não interativo: selecionando automaticamente a opção 1 (recomendada)."
        fi
    fi

    local sel_dev sel_vid sel_pid sel_name sel_mfg sel_prod
    IFS='|' read -r _ sel_dev sel_vid sel_pid sel_name sel_mfg sel_prod _ _ <<< "${sorted_cands[$chosen_idx]}"

    print_info "Inspecionando formatos, resoluções e taxas de quadros em ${sel_dev}..."
    TARGET_MODES=()
    local m_line
    while IFS= read -r m_line; do
        [[ -n "$m_line" ]] && TARGET_MODES+=("$m_line")
    done < <(parse_v4l2_formats_ext "$sel_dev")

    if (( ${#TARGET_MODES[@]} == 0 )); then
        print_error "Não foi possível ler os formatos/resoluções suportados por ${sel_dev} (${sel_vid}:${sel_pid})."
        echo "Verifique com: v4l2-ctl --device ${sel_dev} --list-formats-ext" >&2
        [[ "$mode" == "menu" ]] && return 1
        exit 1
    fi

    TARGET_NAME="$sel_name"
    TARGET_VID="$sel_vid"
    TARGET_PID="$sel_pid"

    compute_target_defaults_from_modes
    detect_audio_capabilities_for_usb "$sel_vid" "$sel_pid" "$sel_mfg" "$sel_prod"

    if ! save_target_config; then
        [[ "$mode" == "menu" ]] && return 1
        exit 1
    fi

    print_ok "Configuração salva em ${TARGET_CONFIG_FILE}!"
    print_target_profile_summary
}

set_active_profile() {
    local prof="$1"
    if [[ -z "$prof" || "$prof" == "default" ]]; then
        ACTIVE_PROFILE_NAME="default"
        TARGET_CONFIG_FILE="${CONFIG_DIR}/target.conf"
        return 0
    fi
    if ! validate_safe_name "$prof"; then
        print_error "Nome de perfil inválido '${prof}'. Use apenas letras, números, '.', '_' e '-'."
        return 1
    fi
    ACTIVE_PROFILE_NAME="$prof"
    TARGET_CONFIG_FILE="${TARGETS_DIR}/${prof}.conf"
    return 0
}

get_profile_summary_line() {
    local file="$1"
    [[ -r "$file" ]] || return 1
    local name vid pid
    name="$(awk -F= '$1=="TARGET_NAME"{print substr($0, index($0,"=")+1); exit}' "$file" 2>/dev/null || true)"
    vid="$(awk -F= '$1=="TARGET_VID"{print substr($0, index($0,"=")+1); exit}' "$file" 2>/dev/null || true)"
    pid="$(awk -F= '$1=="TARGET_PID"{print substr($0, index($0,"=")+1); exit}' "$file" 2>/dev/null || true)"
    name="$(unquote_conf_value "$name")"
    vid="$(unquote_conf_value "$vid")"
    pid="$(unquote_conf_value "$pid")"
    printf '%s (%s:%s)' "${name:-Placa USB}" "${vid:-????}" "${pid:-????}"
}

list_hardware_profiles() {
    print_section "Perfis de Hardware Salvos"
    local found=0 sum badge
    if [[ -r "${CONFIG_DIR}/target.conf" ]]; then
        found=1
        sum="$(get_profile_summary_line "${CONFIG_DIR}/target.conf" 2>/dev/null || echo "Inválido")"
        badge=""
        [[ "$ACTIVE_PROFILE_NAME" == "default" ]] && badge=" ${C_GREEN}[Ativo]${C_RESET}"
        echo "  - ${C_BOLD}default${C_RESET}: ${sum} ${C_DIM}(${CONFIG_DIR}/target.conf)${C_RESET}${badge}"
    fi

    local -a files=()
    shopt -s nullglob
    files=("${TARGETS_DIR}"/*.conf)
    shopt -u nullglob

    local f pname
    for f in "${files[@]}"; do
        found=1
        pname="$(basename "$f" .conf)"
        sum="$(get_profile_summary_line "$f" 2>/dev/null || echo "Inválido")"
        badge=""
        [[ "$ACTIVE_PROFILE_NAME" == "$pname" ]] && badge=" ${C_GREEN}[Ativo]${C_RESET}"
        echo "  - ${C_BOLD}${pname}${C_RESET}: ${sum} ${C_DIM}(${f})${C_RESET}${badge}"
    done

    if (( found == 0 )); then
        print_info "Nenhum perfil salvo ainda. Execute '$(basename "$0") --detect' para detectar sua placa."
    fi
}

manage_hardware_profiles_menu() {
    print_section "Gerenciar / Trocar Placa de Captura (Perfil ativo: ${ACTIVE_PROFILE_NAME})"
    echo "   1) Redetectar hardware no perfil atual (${ACTIVE_PROFILE_NAME})"
    echo "   2) Trocar para outro perfil salvo"
    echo "   3) Criar novo perfil nomeado (detectar outra placa)"
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha [1-3, 0=voltar]: " 1 3 1 || return 0
    case "$REPLY_NUM" in
        0) return 0 ;;
        1)
            if run_hardware_detection_wizard "menu"; then
                load_target_config && detect_hardware_all
            fi
            ;;
        2)
            local -a pnames=() pfiles=()
            if [[ -r "${CONFIG_DIR}/target.conf" ]]; then
                pnames+=("default")
                pfiles+=("${CONFIG_DIR}/target.conf")
            fi
            local -a tfiles=()
            shopt -s nullglob
            tfiles=("${TARGETS_DIR}"/*.conf)
            shopt -u nullglob
            local tf
            for tf in "${tfiles[@]}"; do
                pnames+=("$(basename "$tf" .conf)")
                pfiles+=("$tf")
            done
            if (( ${#pnames[@]} == 0 )); then
                print_warn "Nenhum perfil salvo encontrado."
                return 0
            fi
            echo ""
            local i=0 sum badge
            for (( i = 0; i < ${#pnames[@]}; i++ )); do
                sum="$(get_profile_summary_line "${pfiles[$i]}" 2>/dev/null || echo "Inválido")"
                badge=""
                [[ "${pnames[$i]}" == "$ACTIVE_PROFILE_NAME" ]] && badge=" ${C_GREEN}[Ativo]${C_RESET}"
                printf "  %2d) %-16s ${C_DIM}— %s${C_RESET}%s\n" "$(( i + 1 ))" "${pnames[$i]}" "$sum" "$badge"
            done
            echo "   0) Voltar"
            prompt_number "Escolha o perfil [1-${#pnames[@]}, 0=voltar]: " 1 "${#pnames[@]}" 1 || return 0
            [[ "$REPLY_NUM" == "0" ]] && return 0
            local old_prof="$ACTIVE_PROFILE_NAME"
            set_active_profile "${pnames[$((REPLY_NUM - 1))]}" || return 0
            if load_target_config; then
                if detect_hardware_all 1; then
                    print_ok "Perfil alterado para '${ACTIVE_PROFILE_NAME}' (${TARGET_NAME})."
                else
                    print_warn "A placa do perfil '${ACTIVE_PROFILE_NAME}' não está disponível agora. Mantendo '${old_prof}'."
                    set_active_profile "$old_prof"
                    load_target_config && detect_hardware_all 1 || true
                fi
            else
                print_error "Falha ao carregar o perfil '${ACTIVE_PROFILE_NAME}'. Mantendo '${old_prof}'."
                set_active_profile "$old_prof"
                load_target_config || true
            fi
            ;;
        3)
            local new_prof=""
            while true; do
                printf "%s" "${C_BOLD}Nome do novo perfil (ex.: vhs, hdmi2; 0=voltar): ${C_RESET}"
                if ! IFS= read -r new_prof; then return 0; fi
                new_prof="${new_prof//[[:space:]]/}"
                [[ "$new_prof" == "0" || -z "$new_prof" ]] && return 0
                if [[ "$new_prof" != "default" ]] && validate_safe_name "$new_prof"; then
                    break
                fi
                print_error "Nome inválido '${new_prof}'. Use letras, números, '.', '_' ou '-' (diferente de 'default')."
            done
            local old_prof="$ACTIVE_PROFILE_NAME"
            set_active_profile "$new_prof" || return 0
            if run_hardware_detection_wizard "menu"; then
                load_target_config && detect_hardware_all
            else
                set_active_profile "$old_prof"
                load_target_config || true
            fi
            ;;
    esac
}

ensure_target_config() {
    if [[ ! -r "$TARGET_CONFIG_FILE" ]]; then
        print_info "Arquivo ${TARGET_CONFIG_FILE} não encontrado. Detectando placa de captura automaticamente..."
        run_hardware_detection_wizard "auto"
        load_target_config || {
            print_error "Falha ao carregar o arquivo gerado: ${TARGET_CONFIG_FILE}"
            exit 1
        }
        return 0
    fi

    if ! load_target_config; then
        print_warn "Arquivo ${TARGET_CONFIG_FILE} está incompleto ou inválido. Reexecutando detecção automática..."
        run_hardware_detection_wizard "auto"
        load_target_config || {
            print_error "Falha ao carregar o arquivo de hardware: ${TARGET_CONFIG_FILE}"
            exit 1
        }
    fi
}

# Verifica se outro processo já está usando o dispositivo V4L2 antes de iniciar
check_video_device_busy() {
    local dev="$1"
    (( CLI_DRY_RUN == 1 )) && return 0
    [[ -e "$dev" ]] || return 0

    local -a busy_pids=()
    local pid
    if command -v fuser >/dev/null 2>&1; then
        local out
        out="$(fuser "$dev" 2>/dev/null || true)"
        for pid in $out; do
            pid="${pid//[^0-9]/}"
            [[ -n "$pid" && "$pid" != "$$" ]] && busy_pids+=("$pid")
        done
    elif command -v lsof >/dev/null 2>&1; then
        while IFS= read -r pid; do
            [[ "$pid" =~ ^[0-9]+$ && "$pid" != "$$" ]] && busy_pids+=("$pid")
        done < <(lsof -t "$dev" 2>/dev/null || true)
    else
        # Fallback leve via /proc sem dependências extras
        local fd target p
        shopt -s nullglob
        for fd in /proc/[0-9]*/fd/*; do
            target="$(readlink "$fd" 2>/dev/null || true)"
            if [[ "$target" == "$dev" ]]; then
                p="${fd#/proc/}"; p="${p%%/*}"
                [[ "$p" != "$$" ]] && busy_pids+=("$p")
            fi
        done
        shopt -u nullglob
    fi

    (( ${#busy_pids[@]} == 0 )) && return 0

    # Deduplica PIDs e identifica nomes dos processos
    local -a unique_pids=()
    local -A seen_p=()
    local desc_list="" comm
    for pid in "${busy_pids[@]}"; do
        [[ -n "${seen_p[$pid]:-}" ]] && continue
        seen_p["$pid"]=1
        unique_pids+=("$pid")
        comm="$(cat "/proc/${pid}/comm" 2>/dev/null || ps -p "$pid" -o comm= 2>/dev/null || echo "processo")"
        comm="${comm#"${comm%%[![:space:]]*}"}"; comm="${comm%"${comm##*[![:space:]]}"}"
        desc_list+="${desc_list:+, }${comm} (PID ${pid})"
    done

    print_warn "O dispositivo ${dev} parece estar em uso por: ${C_BOLD}${desc_list}${C_RESET}."
    echo "  Feche o programa que está usando a placa para evitar erro 'Device or resource busy'." >&2
    if [[ -t 0 ]]; then
        echo "   1) Tentar iniciar mesmo assim"
        echo "   0) Cancelar"
        if ! prompt_number "Escolha [1/0]: " 1 1 1 ""; then
            return 1
        fi
        [[ "$REPLY_NUM" == "0" ]] && return 1
        return 0
    fi
    return 1
}

# Contagem regressiva opcional (--delay) antes de iniciar gravação/preview
run_start_delay() {
    local delay_sec="$1"
    local action_label="${2:-gravação}"
    [[ -n "$delay_sec" ]] || return 0
    (( CLI_DRY_RUN == 1 )) && return 0

    local total_int
    total_int="$(LC_NUMERIC=C awk -v s="$delay_sec" 'BEGIN { v = int(s + 0.5); if (v < 1) v = 1; print v }')"
    print_info "Atraso inicial ativado (${CLI_DELAY_RAW:-${total_int}s}). Pressione Ctrl+C para cancelar."

    local cancelled=0
    on_delay_int() { cancelled=1; }
    trap on_delay_int INT TERM

    local rem="$total_int"
    local spid=""
    while (( rem > 0 && cancelled == 0 )); do
        printf "\r${C_YELLOW}[AGUARDANDO]${C_RESET} Iniciando %s em %2ds... " "$action_label" "$rem"
        sleep 1 &
        spid=$!
        wait "$spid" 2>/dev/null || true
        if (( cancelled == 1 )); then
            kill "$spid" 2>/dev/null || true
            wait "$spid" 2>/dev/null || true
            break
        fi
        (( rem-- ))
    done
    trap - INT TERM
    printf "\r%-60s\r" ""

    if (( cancelled == 1 )); then
        print_info "Início cancelado durante a contagem regressiva."
        return 1
    fi
    return 0
}

# Aviso amigável (não bloqueante) para combinações pesadas em tempo real
check_realtime_performance_warning() {
    (( CFG_VIDEO_COPY == 1 )) && return 0
    [[ -n "$CFG_HW_ACTIVE" ]] && return 0

    local cores mem_mb
    cores="$(nproc 2>/dev/null || echo 2)"
    mem_mb="$(awk '/MemTotal:/ { printf "%d", int($2 / 1024) }' /proc/meminfo 2>/dev/null || echo 4096)"
    local w="${CFG_RESOLUTION%x*}" h="${CFG_RESOLUTION#*x}"
    [[ "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || return 0

    local px_per_sec
    px_per_sec="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int(w * h * fps) }')"
    # Referência: 1080p30 = 62.2M px/s | 720p30 = 27.6M px/s | 1080p60 = 124.4M px/s | 4K18 = 149.3M px/s

    local reason=""
    case "$CFG_VCODEC_ID" in
        av1)
            if (( px_per_sec >= 27000000 && cores <= 6 )); then
                reason="AV1 em tempo real exige bastante CPU (${cores} núcleos detectados)"
            fi
            ;;
        vp9|h265)
            if (( px_per_sec >= 100000000 )); then
                reason="${CFG_VCODEC_NAME} em ${CFG_RESOLUTION} @ ${CFG_FPS}fps exige alto poder de CPU"
            elif (( px_per_sec >= 55000000 && (cores <= 4 || mem_mb <= 4500) )); then
                reason="${CFG_VCODEC_NAME} em ${CFG_RESOLUTION} @ ${CFG_FPS}fps pode ser pesado neste equipamento (${cores} núcleos / ${mem_mb} MB RAM)"
            fi
            ;;
        h264)
            if (( px_per_sec >= 110000000 && cores <= 4 )); then
                reason="H.264 em ${CFG_RESOLUTION} @ ${CFG_FPS}fps pode sobrecarregar a CPU (${cores} núcleos)"
            fi
            ;;
        prores|ffv1|huffyuv|utvideo|rawvideo)
            if (( px_per_sec >= 100000000 )); then
                reason="${CFG_VCODEC_NAME} em ${CFG_RESOLUTION} @ ${CFG_FPS}fps gera escrita intensa em disco"
            fi
            ;;
    esac

    if [[ -n "$reason" ]]; then
        print_warn "Desempenho: ${reason}. Se notar perda de quadros, prefira H.264, 720p30 ou Preset 9 (MJPEG copy)."
    fi
}

# Inspeção rápida pós-gravação com ffprobe (duração, streams, FPS real e bitrate médio)
show_post_recording_probe() {
    local file_path="$1"
    command -v ffprobe >/dev/null 2>&1 || return 0
    [[ -f "$file_path" ]] || return 0

    local probe_out
    probe_out="$(
        ffprobe -v error \
            -show_entries format=duration,bit_rate \
            -show_entries stream=codec_type,codec_name,width,height,avg_frame_rate,r_frame_rate,sample_rate,channels \
            -of default=noprint_wrappers=1 "$file_path" 2>/dev/null || true
    )"

    if [[ -z "$probe_out" ]]; then
        print_warn "Verificação ffprobe: não foi possível ler metadados de '${file_path}' (container pode estar incompleto)."
        return 0
    fi

    local summary
    summary="$(LC_NUMERIC=C awk -F= '
        function eval_fps(s,    a) {
            if (s == "" || s == "0/0" || s == "N/A") return ""
            if (index(s, "/") > 0) {
                split(s, a, "/")
                if ((a[2] + 0) > 0) return sprintf("%.2f", (a[1] + 0) / (a[2] + 0))
                return ""
            }
            return sprintf("%.2f", s + 0)
        }
        $1 == "duration" && dur == "" && $2 != "N/A" { dur = $2 }
        $1 == "bit_rate" && br == "" && $2 != "N/A" { br = $2 }
        $1 == "codec_type" { cur = $2; next }
        cur == "video" {
            if ($1 == "codec_name" && vcodec == "") vcodec = $2
            else if ($1 == "width" && vw == "") vw = $2
            else if ($1 == "height" && vh == "") vh = $2
            else if ($1 == "avg_frame_rate" && vavg == "") vavg = $2
            else if ($1 == "r_frame_rate" && vr == "") vr = $2
        }
        cur == "audio" {
            if ($1 == "codec_name" && acodec == "") acodec = $2
            else if ($1 == "sample_rate" && asr == "") asr = $2
            else if ($1 == "channels" && ach == "") ach = $2
        }
        END {
            fps = eval_fps(vavg)
            if (fps == "" || (fps + 0) <= 0) fps = eval_fps(vr)
            printf "%s|%s|%s|%s|%s|%s|%s|%s|%s", dur, br, vcodec, vw, vh, fps, acodec, asr, ach
        }
    ' <<< "$probe_out")"

    local dur br vcodec vw vh fps acodec asr ach
    IFS='|' read -r dur br vcodec vw vh fps acodec asr ach <<< "$summary"

    if [[ -z "$vcodec" ]]; then
        print_warn "Verificação ffprobe: nenhum stream de vídeo válido encontrado em '${file_path}'."
        return 0
    fi

    local dur_txt="desconhecida" br_txt=""
    if [[ -n "$dur" ]]; then
        dur_txt="$(LC_NUMERIC=C awk -v d="$dur" '
            BEGIN {
                if (d < 60) printf "%.1fs", d
                else {
                    sec = int(d + 0.5)
                    h = int(sec / 3600); m = int((sec % 3600) / 60); r = sec % 60
                    if (h > 0) printf "%dh %02dmin %02ds", h, m, r
                    else printf "%dmin %02ds", m, r
                }
            }
        ')"
    fi
    if [[ -n "$br" && "$br" =~ ^[0-9]+$ && "$br" -gt 0 ]]; then
        br_txt="$(LC_NUMERIC=C awk -v b="$br" '
            BEGIN {
                if (b >= 1000000) printf " | Bitrate médio: %.2f Mbps", b / 1000000.0
                else printf " | Bitrate médio: %.0f kbps", b / 1000.0
            }
        ')"
    fi

    echo "  Verificação: ${C_GREEN}Arquivo íntegro (ffprobe OK)${C_RESET} — Duração: ${C_BOLD}${dur_txt}${C_RESET}${br_txt}"
    local v_line="${vcodec} ${vw}x${vh}"
    [[ -n "$fps" ]] && v_line+=" @ ${fps} fps"
    if [[ -n "$acodec" ]]; then
        echo "  Streams:     Vídeo: ${v_line}  |  Áudio: ${acodec} ${asr} Hz (${ach}ch)"
    else
        echo "  Streams:     Vídeo: ${v_line}  |  Áudio: nenhum"
        if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]]; then
            print_warn "Áudio estava configurado, mas não foi detectado no arquivo final!"
        fi
    fi
}

# ------------------------------------------------------------------------------
# Detecção de dispositivos ativos conforme target.conf e teste de áudio
# ------------------------------------------------------------------------------
check_sysfs_vid_pid() {
    local sys_video="$1"
    local usb_info vid pid
    usb_info="$(get_sysfs_usb_info "$sys_video" 2>/dev/null || true)"
    [[ -n "$usb_info" ]] || return 1
    IFS='|' read -r vid pid _ _ _ <<< "$usb_info"
    [[ "$vid" == "$TARGET_VID" && "$pid" == "$TARGET_PID" ]]
}

is_video_capture_node() {
    local dev="$1"
    local sys_video="$2"

    local info_out
    info_out="$(v4l2-ctl --device "$dev" --info 2>/dev/null || true)"
    if [[ -n "$info_out" ]]; then
        if awk '
            /Device Caps/ { in_caps=1; next }
            in_caps && /^[^[:space:]]/ { in_caps=0 }
            in_caps && /Video Capture/ { found=1 }
            END { exit (found ? 0 : 1) }
        ' <<< "$info_out"; then
            return 0
        fi
        return 1
    fi

    if v4l2-ctl --device "$dev" --list-formats 2>/dev/null | grep -Eq "'[A-Za-z0-9 ]{4}'"; then
        return 0
    fi
    if [[ -r "${sys_video}/index" && "$(cat "${sys_video}/index" 2>/dev/null)" == "0" ]]; then
        return 0
    fi
    return 1
}

detect_video_device() {
    local allow_fail="${1:-0}"
    VIDEO_DEV=""
    local matched_any=0
    local perm_error_dev=""
    local sys_video dev props vid pid

    local -a video_nodes=()
    shopt -s nullglob
    video_nodes=(/sys/class/video4linux/video*)
    shopt -u nullglob

    if (( ${#video_nodes[@]} == 0 )); then
        print_error "Nenhum dispositivo /dev/video* encontrado no sistema."
        echo "Conecte a placa ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID}) e tente novamente." >&2
        (( allow_fail == 1 )) && return 1 || exit 1
    fi

    local sorted_nodes
    sorted_nodes="$(printf '%s\n' "${video_nodes[@]}" | sort -V)"

    while IFS= read -r sys_video; do
        [[ -z "$sys_video" ]] && continue
        dev="/dev/$(basename "$sys_video")"
        [[ -e "$dev" ]] || continue

        local is_target=0
        props="$(udevadm info --query=property --name="$dev" 2>/dev/null || true)"
        vid="$(awk -F= '$1=="ID_VENDOR_ID"{print tolower($2)}' <<< "$props")"
        pid="$(awk -F= '$1=="ID_MODEL_ID"{print tolower($2)}' <<< "$props")"

        if [[ "$vid" == "$TARGET_VID" && "$pid" == "$TARGET_PID" ]]; then
            is_target=1
        elif check_sysfs_vid_pid "$sys_video"; then
            is_target=1
        fi

        if (( is_target == 1 )); then
            matched_any=1
            if [[ ! -r "$dev" || ! -w "$dev" ]]; then
                if [[ -r "${sys_video}/index" && "$(cat "${sys_video}/index" 2>/dev/null)" == "0" ]]; then
                    perm_error_dev="$dev"
                elif [[ -z "$perm_error_dev" ]]; then
                    perm_error_dev="$dev"
                fi
                continue
            fi

            if is_video_capture_node "$dev" "$sys_video"; then
                VIDEO_DEV="$dev"
                return 0
            fi
        fi
    done <<< "$sorted_nodes"

    if [[ -n "$perm_error_dev" ]]; then
        print_error "Placa ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID}) encontrada em ${perm_error_dev}, mas sem permissão de leitura/escrita."
        echo "Verifique se o seu usuário pertence ao grupo 'video':" >&2
        echo "  sudo usermod -aG video \"\$USER\"" >&2
        echo "Depois encerre a sessão e faça login novamente." >&2
        (( allow_fail == 1 )) && return 1 || exit 1
    fi

    if (( matched_any == 1 )); then
        print_error "Placa ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID}) detectada, mas nenhum nó V4L2 com capacidade 'Video Capture' foi encontrado."
        echo "Verifique o driver uvcvideo com 'v4l2-ctl --list-devices' e 'dmesg | tail'." >&2
        (( allow_fail == 1 )) && return 1 || exit 1
    fi

    print_error "Placa de captura ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID}) não detectada."
    echo "Verifique se a placa está conectada com 'lsusb'." >&2
    echo "Se conectou outra placa de captura, atualize o perfil com: $(basename "$0") --detect" >&2
    (( allow_fail == 1 )) && return 1 || exit 1
}

detect_audio_device() {
    AUDIO_BACKEND=""
    AUDIO_INPUT=""
    AUDIO_DESC=""
    AUDIO_AVAILABLE=0

    # Prioridade 1a: Fonte PipeWire exata configurada em TARGET_AUDIO_PW_SOURCE (se ativa no momento)
    local pw_info pw_source
    if command -v pactl >/dev/null 2>&1 && [[ -n "$TARGET_AUDIO_PW_SOURCE" ]]; then
        pw_source="$(
            pactl list short sources 2>/dev/null | awk -v want="$TARGET_AUDIO_PW_SOURCE" '
                $2 == want { print $2; exit }
            '
        )"
        if [[ -n "$pw_source" ]]; then
            AUDIO_BACKEND="pulse"
            AUDIO_INPUT="$pw_source"
            AUDIO_DESC="PipeWire/Pulse (${pw_source})"
            AUDIO_AVAILABLE=1
            return 0
        fi
    fi

    # Prioridade 1b: PipeWire / PulseAudio por VID:PID exato
    pw_info="$(find_pw_source_by_vid_pid "$TARGET_VID" "$TARGET_PID" 2>/dev/null || true)"
    if [[ -n "$pw_info" ]]; then
        pw_source="${pw_info%%|*}"
        if [[ -n "$pw_source" ]]; then
            AUDIO_BACKEND="pulse"
            AUDIO_INPUT="$pw_source"
            AUDIO_DESC="PipeWire/Pulse (${pw_source})"
            AUDIO_AVAILABLE=1
            return 0
        fi
    fi

    # Prioridade 1c: PipeWire / PulseAudio por padrão TARGET_AUDIO_PW_MATCH (ignora .monitor)
    if command -v pactl >/dev/null 2>&1 && [[ -n "$TARGET_AUDIO_PW_MATCH" ]]; then
        pw_source="$(
            pactl list short sources 2>/dev/null | awk -v pat="${TARGET_AUDIO_PW_MATCH,,}" '
                $2 !~ /\.monitor$/ && tolower($2) ~ pat {
                    print $2
                    exit
                }
            '
        )"
        if [[ -n "$pw_source" ]]; then
            AUDIO_BACKEND="pulse"
            AUDIO_INPUT="$pw_source"
            AUDIO_DESC="PipeWire/Pulse (${pw_source})"
            AUDIO_AVAILABLE=1
            return 0
        fi
    fi

    # Prioridade 2a: ALSA por VID:PID exato no sysfs
    local alsa_info card_num dev_num
    alsa_info="$(find_alsa_card_by_vid_pid "$TARGET_VID" "$TARGET_PID" 2>/dev/null || true)"
    if [[ -n "$alsa_info" ]]; then
        IFS='|' read -r card_num dev_num <<< "$alsa_info"
        AUDIO_BACKEND="alsa"
        AUDIO_INPUT="plughw:${card_num},${dev_num}"
        AUDIO_DESC="ALSA (${AUDIO_INPUT})"
        AUDIO_AVAILABLE=1
        return 0
    fi

    # Prioridade 2b: Fallback ALSA via arecord -l com TARGET_AUDIO_ALSA_MATCH
    if command -v arecord >/dev/null 2>&1 && [[ -n "$TARGET_AUDIO_ALSA_MATCH" ]]; then
        local alsa_pair
        alsa_pair="$(
            arecord -l 2>/dev/null | awk -v pat="${TARGET_AUDIO_ALSA_MATCH,,}" '
                /^card [0-9]+:/ && tolower($0) ~ pat {
                    card=""; dev="0"
                    if (match($0, /card ([0-9]+):/, m)) card=m[1]
                    if (match($0, /device ([0-9]+):/, d)) dev=d[1]
                    if (card != "") {
                        print card "," dev
                        exit
                    }
                }
            '
        )"
        if [[ -n "$alsa_pair" ]]; then
            AUDIO_BACKEND="alsa"
            AUDIO_INPUT="plughw:${alsa_pair}"
            AUDIO_DESC="ALSA (${AUDIO_INPUT})"
            AUDIO_AVAILABLE=1
            return 0
        fi
    fi

    return 1
}

detect_hardware_all() {
    local allow_fail="${1:-0}"
    detect_video_device "$allow_fail" || return 1
    if ! detect_audio_device; then
        if [[ "$TARGET_HAS_AUDIO" == "0" ]]; then
            AUDIO_AVAILABLE=0
            AUDIO_DESC="Sem áudio integrado (conforme target.conf)"
            return 0
        fi
        print_warn "Fonte de áudio da placa ${TARGET_NAME} não foi detectada (PipeWire/ALSA)."
        if (( CLI_DRY_RUN == 1 )); then
            AUDIO_AVAILABLE=0
            AUDIO_DESC="Sem áudio (dispositivo não detectado)"
            return 0
        fi
        echo "  1) Continuar gravando/visualizando SEM áudio"
        echo "  0) Encerrar o script"
        if ! prompt_number "Escolha [1/0]: " 1 1 1 ""; then
            (( allow_fail == 1 )) && return 1 || exit 1
        fi
        if [[ "$REPLY_NUM" == "0" ]]; then
            (( allow_fail == 1 )) && return 1
            print_info "Encerrado pelo usuário."
            exit 1
        fi
        AUDIO_AVAILABLE=0
        AUDIO_DESC="Sem áudio (dispositivo não detectado)"
    fi
}

# Captura 2 segundos de áudio e analisa níveis de volume (volumedetect)
test_audio_signal() {
    if (( AUDIO_AVAILABLE == 0 )); then
        print_warn "Nenhuma fonte de áudio disponível para teste."
        return 1
    fi

    print_info "Analisando sinal de áudio por 2 segundos (${AUDIO_DESC})..."
    local vol_out mean_db max_db
    vol_out="$(
        ffmpeg -hide_banner -loglevel info \
            -f "$AUDIO_BACKEND" -ar "${TARGET_AUDIO_SAMPLE_RATE:-48000}" -ac "${TARGET_AUDIO_CHANNELS:-2}" -t 2 -i "$AUDIO_INPUT" \
            -af volumedetect -f null - </dev/null 2>&1 || true
    )"
    mean_db="$(awk '/mean_volume:/ {for(i=1;i<=NF;i++) if($i=="mean_volume:") print $(i+1)}' <<< "$vol_out" | tail -n 1)"
    max_db="$(awk '/max_volume:/ {for(i=1;i<=NF;i++) if($i=="max_volume:") print $(i+1)}' <<< "$vol_out" | tail -n 1)"

    if [[ -z "$mean_db" || -z "$max_db" ]]; then
        print_error "Não foi possível medir o sinal de áudio (dispositivo ocupado ou indisponível)."
        return 1
    fi

    echo "  Volume médio: ${C_BOLD}${mean_db} dB${C_RESET}  |  Pico máximo: ${C_BOLD}${max_db} dB${C_RESET}"
    local status
    status="$(LC_NUMERIC=C awk -v m="$max_db" '
        BEGIN {
            if (tolower(m) ~ /^-?inf/) { print "silent"; exit }
            mn = m + 0.0
            if (mn <= -70.0) print "silent"
            else if (mn >= -0.5) print "clipping"
            else print "ok"
        }
    ')"
    case "$status" in
        silent)
            print_warn "Sinal muito baixo ou mudo! Verifique se a fonte de áudio está enviando som."
            ;;
        clipping)
            print_warn "Áudio muito alto / próximo de saturação (clipping)! Considere baixar o volume da fonte."
            ;;
        ok)
            print_ok "Sinal de áudio presente e em nível saudável!"
            ;;
    esac
    return 0
}

# ------------------------------------------------------------------------------
# Espaço livre em disco e estimativa de duração máxima
# ------------------------------------------------------------------------------
get_disk_free_bytes() {
    local target="$1"
    local dir="$target"
    while [[ -n "$dir" && "$dir" != "/" && ! -d "$dir" ]]; do
        dir="$(dirname -- "$dir")"
    done
    [[ -d "$dir" ]] || dir="$PWD"
    df -B1 -P "$dir" 2>/dev/null | awk 'NR==2 {print $4}'
}

estimate_recording_kbps() {
    local v_kbps=0 a_kbps=0
    local w="${CFG_RESOLUTION%x*}" h="${CFG_RESOLUTION#*x}"

    case "$CFG_QUALITY_MODE" in
        bitrate)
            v_kbps="$(bitrate_to_kbps "$CFG_VBITRATE")"
            ;;
        crf|qv)
            if [[ -n "$CFG_VMAXRATE" ]]; then
                local cap_k
                cap_k="$(bitrate_to_kbps "$CFG_VMAXRATE")"
                v_kbps=$(( (cap_k * 75) / 100 ))
            elif [[ -n "$CFG_SVT_MBR" ]]; then
                v_kbps=$(( (CFG_SVT_MBR * 75) / 100 ))
            else
                v_kbps=6000
            fi
            ;;
        prores)
            local lin_scale base_m=147
            case "$CFG_PRORES_PROFILE" in
                0) base_m=45 ;;
                1) base_m=102 ;;
                2) base_m=147 ;;
                3) base_m=220 ;;
            esac
            v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" -v bm="$base_m" 'BEGIN { printf "%d", int(bm * 1000 * (w*h*fps)/(1920.0*1080.0*30.0)) }')"
            ;;
        copy)
            case "$CFG_INPUT_FMT" in
                mjpeg)
                    v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int(45000 * (w*h*fps)/(1920.0*1080.0*30.0)) }')"
                    ;;
                h264)
                    v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int(15000 * (w*h*fps)/(1920.0*1080.0*30.0)) }')"
                    ;;
                nv12|nv21|yuv420p)
                    # 4:2:0 bruto = 12 bits/pixel
                    v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int((w*h*fps*12.0)/1000.0) }')"
                    ;;
                rgb24|bgr24)
                    # RGB 24-bit bruto
                    v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int((w*h*fps*24.0)/1000.0) }')"
                    ;;
                *)
                    # YUYV / UYVY 4:2:2 bruto = 16 bits/pixel
                    v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int((w*h*fps*16.0)/1000.0) }')"
                    ;;
            esac
            ;;
        lossless)
            # Lossless comprimido (~35–55% do YUYV bruto)
            v_kbps="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%d", int((w*h*fps*16.0*0.45)/1000.0) }')"
            ;;
        *)
            v_kbps=8000
            ;;
    esac

    if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]]; then
        if [[ -n "$CFG_ABITRATE" ]]; then
            a_kbps="$(bitrate_to_kbps "$CFG_ABITRATE")"
        else
            case "$CFG_ACODEC_ID" in
                flac|alac) a_kbps=900 ;;
                pcm16)     a_kbps=$(( (CFG_ASAMPLE_RATE * CFG_ACHANNELS * 16) / 1000 )) ;;
                pcm24)     a_kbps=$(( (CFG_ASAMPLE_RATE * CFG_ACHANNELS * 24) / 1000 )) ;;
                *)         a_kbps=192 ;;
            esac
        fi
    fi

    local total=$(( v_kbps + a_kbps ))
    (( total < 200 )) && total=200
    echo "$total"
}

show_disk_summary_for_recording() {
    local free_bytes est_kbps
    free_bytes="$(get_disk_free_bytes "$OUTPUT_DIR")"
    [[ -z "$free_bytes" || ! "$free_bytes" =~ ^[0-9]+$ ]] && return 0

    est_kbps="$(estimate_recording_kbps)"
    local free_human gb_per_hour max_sec max_human
    free_human="$(format_bytes_human "$free_bytes")"
    gb_per_hour="$(LC_NUMERIC=C awk -v k="$est_kbps" 'BEGIN { printf "%.1f", (k * 1000.0 / 8.0) * 3600.0 / 1073741824.0 }')"
    max_sec="$(LC_NUMERIC=C awk -v b="$free_bytes" -v k="$est_kbps" 'BEGIN { bps = (k * 1000.0) / 8.0; if (bps > 0) printf "%d", int(b / bps); else print 0 }')"
    max_human="$(format_duration_human "$max_sec")"

    echo "  Disco livre: ${C_BOLD}${free_human}${C_RESET} ${C_DIM}(~${gb_per_hour} GB/h estimados — cabem ~${max_human})${C_RESET}"
    if (( free_bytes < 524288000 )); then
        print_warn "Pouco espaço livre em disco (${free_human}) na partição de ${OUTPUT_DIR}!"
    fi
}

# ------------------------------------------------------------------------------
# Salvar / Carregar configurações personalizadas (last.conf e presets nomeados)
# ------------------------------------------------------------------------------
save_cfg_to_file() {
    local dest_file="$1"
    local header_comment="${2:-Configuração salva pelo gravagil.sh}"
    local parent_dir
    parent_dir="$(dirname -- "$dest_file")"
    mkdir -p -- "$parent_dir" 2>/dev/null || return 1
    {
        echo "# ${header_comment}"
        echo "CFG_VCODEC_ID=$(quote_conf_value "$CFG_VCODEC_ID")"
        echo "CFG_VCODEC_NAME=$(quote_conf_value "$CFG_VCODEC_NAME")"
        echo "CFG_VENCODER=$(quote_conf_value "$CFG_VENCODER")"
        echo "CFG_CONTAINER=$(quote_conf_value "$CFG_CONTAINER")"
        echo "CFG_ACODEC_ID=$(quote_conf_value "$CFG_ACODEC_ID")"
        echo "CFG_ACODEC_NAME=$(quote_conf_value "$CFG_ACODEC_NAME")"
        echo "CFG_AENCODER=$(quote_conf_value "$CFG_AENCODER")"
        echo "CFG_INPUT_FMT=$(quote_conf_value "$CFG_INPUT_FMT")"
        echo "CFG_VIDEO_COPY=$(quote_conf_value "$CFG_VIDEO_COPY")"
        echo "CFG_RESOLUTION=$(quote_conf_value "$CFG_RESOLUTION")"
        echo "CFG_FPS=$(quote_conf_value "$CFG_FPS")"
        echo "CFG_QUALITY_MODE=$(quote_conf_value "$CFG_QUALITY_MODE")"
        echo "CFG_CRF=$(quote_conf_value "$CFG_CRF")"
        echo "CFG_QV=$(quote_conf_value "$CFG_QV")"
        echo "CFG_VBITRATE=$(quote_conf_value "$CFG_VBITRATE")"
        echo "CFG_VMAXRATE=$(quote_conf_value "$CFG_VMAXRATE")"
        echo "CFG_VBUFSIZE=$(quote_conf_value "$CFG_VBUFSIZE")"
        echo "CFG_SVT_MBR=$(quote_conf_value "$CFG_SVT_MBR")"
        echo "CFG_PRORES_PROFILE=$(quote_conf_value "$CFG_PRORES_PROFILE")"
        echo "CFG_QUALITY_DESC=$(quote_conf_value "$CFG_QUALITY_DESC")"
        echo "CFG_ABITRATE=$(quote_conf_value "$CFG_ABITRATE")"
        echo "CFG_ASAMPLE_RATE=$(quote_conf_value "$CFG_ASAMPLE_RATE")"
        echo "CFG_ACHANNELS=$(quote_conf_value "$CFG_ACHANNELS")"
        echo "CFG_HW_MODE=$(quote_conf_value "$CFG_HW_MODE")"
        echo "CFG_DEINTERLACE=$(quote_conf_value "$CFG_DEINTERLACE")"
        echo "CFG_AUDIO_OFFSET_SEC=$(quote_conf_value "$CFG_AUDIO_OFFSET_SEC")"
        echo "CFG_AUDIO_OFFSET_RAW=$(quote_conf_value "$CFG_AUDIO_OFFSET_RAW")"
        echo "CFG_AUDIO_GAIN=$(quote_conf_value "$CFG_AUDIO_GAIN")"
        echo "CFG_AUDIO_GAIN_RAW=$(quote_conf_value "$CFG_AUDIO_GAIN_RAW")"
        echo "CFG_AUDIO_GAIN_BOOST=$(quote_conf_value "$CFG_AUDIO_GAIN_BOOST")"
        echo "CFG_CROP=$(quote_conf_value "$CFG_CROP")"
        echo "CFG_ASPECT=$(quote_conf_value "$CFG_ASPECT")"
    } > "$dest_file" 2>/dev/null
}

load_cfg_from_file() {
    local src_file="$1"
    local label="$2"
    [[ -r "$src_file" ]] || return 1

    reset_cfg
    CFG_LABEL="$label"

    local line key raw_val val
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        raw_val="${line#*=}"

        # Compatibilidade com arquivos antigos gravados via printf %q (escapes com \)
        if [[ "$raw_val" == \'*\' || "$raw_val" == \"*\" ]]; then
            val="$(unquote_conf_value "$raw_val")"
        else
            val="${raw_val//\\/}"
        fi

        case "$key" in
            CFG_VCODEC_ID)        CFG_VCODEC_ID="$val" ;;
            CFG_VCODEC_NAME)      CFG_VCODEC_NAME="$val" ;;
            CFG_VENCODER)         CFG_VENCODER="$val" ;;
            CFG_CONTAINER)        CFG_CONTAINER="$val" ;;
            CFG_ACODEC_ID)        CFG_ACODEC_ID="$val" ;;
            CFG_ACODEC_NAME)      CFG_ACODEC_NAME="$val" ;;
            CFG_AENCODER)         CFG_AENCODER="$val" ;;
            CFG_INPUT_FMT)        CFG_INPUT_FMT="$val" ;;
            CFG_VIDEO_COPY)       CFG_VIDEO_COPY="$val" ;;
            CFG_RESOLUTION)       CFG_RESOLUTION="$val" ;;
            CFG_FPS)              CFG_FPS="$val" ;;
            CFG_QUALITY_MODE)     CFG_QUALITY_MODE="$val" ;;
            CFG_CRF)              CFG_CRF="$val" ;;
            CFG_QV)               CFG_QV="$val" ;;
            CFG_VBITRATE)         CFG_VBITRATE="$val" ;;
            CFG_VMAXRATE)         CFG_VMAXRATE="$val" ;;
            CFG_VBUFSIZE)         CFG_VBUFSIZE="$val" ;;
            CFG_SVT_MBR)          CFG_SVT_MBR="$val" ;;
            CFG_PRORES_PROFILE)   CFG_PRORES_PROFILE="$val" ;;
            CFG_QUALITY_DESC)     CFG_QUALITY_DESC="$val" ;;
            CFG_ABITRATE)         CFG_ABITRATE="$val" ;;
            CFG_ASAMPLE_RATE)     CFG_ASAMPLE_RATE="$val" ;;
            CFG_ACHANNELS)        CFG_ACHANNELS="$val" ;;
            CFG_HW_MODE)          CFG_HW_MODE="$val" ;;
            CFG_DEINTERLACE)      CFG_DEINTERLACE="$val" ;;
            CFG_AUDIO_OFFSET_SEC) CFG_AUDIO_OFFSET_SEC="$val" ;;
            CFG_AUDIO_OFFSET_RAW) CFG_AUDIO_OFFSET_RAW="$val" ;;
            CFG_AUDIO_GAIN)       CFG_AUDIO_GAIN="$val" ;;
            CFG_AUDIO_GAIN_RAW)   CFG_AUDIO_GAIN_RAW="$val" ;;
            CFG_AUDIO_GAIN_BOOST) CFG_AUDIO_GAIN_BOOST="$val" ;;
            CFG_CROP)             CFG_CROP="$val" ;;
            CFG_ASPECT)           CFG_ASPECT="$val" ;;
        esac
    done < "$src_file"

    [[ -n "$CFG_VCODEC_ID" && -n "$CFG_CONTAINER" ]] || return 1

    # Sobreposições explícitas da linha de comando têm prioridade sobre o perfil salvo
    if (( CLI_HW_EXPLICIT == 1 )); then
        CFG_HW_MODE="$CLI_HW_MODE"
    fi
    if (( CLI_DEINTERLACE == 1 )); then
        CFG_DEINTERLACE=1
    fi
    if [[ -n "$CLI_AUDIO_OFFSET_SEC" ]]; then
        CFG_AUDIO_OFFSET_SEC="$CLI_AUDIO_OFFSET_SEC"
        CFG_AUDIO_OFFSET_RAW="$CLI_AUDIO_OFFSET_RAW"
    fi
    if [[ -n "$CLI_AUDIO_GAIN" ]]; then
        CFG_AUDIO_GAIN="$CLI_AUDIO_GAIN"
        CFG_AUDIO_GAIN_RAW="$CLI_AUDIO_GAIN_RAW"
        CFG_AUDIO_GAIN_BOOST="$CLI_AUDIO_GAIN_BOOST"
    fi
    if [[ -n "$CLI_CROP" ]]; then
        CFG_CROP="$CLI_CROP"
    fi
    if [[ -n "$CLI_ASPECT" ]]; then
        CFG_ASPECT="$CLI_ASPECT"
    fi

    if (( ${#TARGET_MODES[@]} > 0 )) && ! target_mode_exists "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$CFG_FPS"; then
        print_warn "A configuração salva (${CFG_INPUT_FMT} ${CFG_RESOLUTION} @ ${CFG_FPS}fps) não consta na matriz de ${TARGET_NAME} em target.conf."
    fi
    return 0
}

save_last_custom_config() {
    save_cfg_to_file "$LAST_CONFIG_FILE" "Última configuração personalizada salva automaticamente pelo gravagil.sh" || true
}

load_last_custom_config() {
    load_cfg_from_file "$LAST_CONFIG_FILE" "Última configuração personalizada"
}

save_named_preset() {
    local pname="$1"
    if ! validate_safe_name "$pname"; then
        print_error "Nome de preset inválido '${pname}'. Use letras, números, '.', '_' ou '-'."
        return 1
    fi
    local pfile="${PRESETS_DIR}/${pname}.conf"
    if save_cfg_to_file "$pfile" "Preset personalizado '${pname}' salvo pelo gravagil.sh"; then
        print_ok "Preset personalizado '${pname}' salvo em ${pfile}."
        return 0
    fi
    print_error "Não foi possível salvar o preset '${pname}' em ${pfile}."
    return 1
}

load_named_preset() {
    local pname="$1"
    if ! validate_safe_name "$pname"; then
        print_error "Nome de preset inválido '${pname}'."
        return 1
    fi
    local pfile="${PRESETS_DIR}/${pname}.conf"
    load_cfg_from_file "$pfile" "Preset personalizado '${pname}'"
}

get_cfg_file_summary() {
    local src_file="$1"
    [[ -r "$src_file" ]] || return 1
    (
        TARGET_MODES=()
        load_cfg_from_file "$src_file" "" >/dev/null 2>&1 || exit 1
        local a_desc="$CFG_ACODEC_NAME"
        [[ -n "$CFG_ABITRATE" ]] && a_desc="${a_desc} ${CFG_ABITRATE}"
        printf '%s | %s @ %sfps | %s | .%s' "$CFG_VCODEC_NAME" "$CFG_RESOLUTION" "$CFG_FPS" "$a_desc" "$CFG_CONTAINER"
    )
}

get_last_custom_summary() {
    get_cfg_file_summary "$LAST_CONFIG_FILE"
}

list_saved_presets() {
    print_section "Presets Personalizados Salvos (${PRESETS_DIR})"
    local -a pfiles=()
    shopt -s nullglob
    pfiles=("${PRESETS_DIR}"/*.conf)
    shopt -u nullglob

    if (( ${#pfiles[@]} == 0 )); then
        print_info "Nenhum preset personalizado salvo ainda. Use '--save-preset <nome>' ou o menu (opção 12)."
        return 0
    fi

    local f pname sum
    for f in "${pfiles[@]}"; do
        pname="$(basename "$f" .conf)"
        sum="$(get_cfg_file_summary "$f" 2>/dev/null || echo "Inválido")"
        printf "  - ${C_BOLD}%-18s${C_RESET} ${C_DIM}%s${C_RESET}\n" "$pname" "$sum"
    done
}

# Menu interativo para repetir last.conf ou gerenciar presets personalizados nomeados
# Retorna 0 se o usuário selecionou uma configuração pronta para gravar, 2 para voltar ao menu principal.
manage_saved_presets_menu() {
    local -a pfiles=()
    shopt -s nullglob
    pfiles=("${PRESETS_DIR}"/*.conf)
    shopt -u nullglob

    local has_last=0
    [[ -r "$LAST_CONFIG_FILE" ]] && has_last=1

    # Caso simples: existe apenas last.conf e nenhum preset nomeado -> pergunta rápida ou executa
    if (( has_last == 0 && ${#pfiles[@]} == 0 )); then
        print_warn "Nenhuma configuração personalizada salva ainda. Use a opção 11 primeiro."
        return 2
    fi

    print_section "Configurações Personalizadas Salvas"
    local -a actions=()
    local idx=0 sum f pname

    if (( has_last == 1 )); then
        (( idx++ ))
        sum="$(get_last_custom_summary 2>/dev/null || echo "Inválido")"
        printf "  %2d) ${C_BOLD}Repetir última personalizada${C_RESET} ${C_DIM}(%s)${C_RESET}\n" "$idx" "$sum"
        actions+=("last:")
    fi

    for f in "${pfiles[@]}"; do
        (( idx++ ))
        pname="$(basename "$f" .conf)"
        sum="$(get_cfg_file_summary "$f" 2>/dev/null || echo "Inválido")"
        printf "  %2d) Preset ${C_BOLD}%-16s${C_RESET} ${C_DIM}(%s)${C_RESET}\n" "$idx" "$pname" "$sum"
        actions+=("use:${pname}")
    done

    if (( has_last == 1 )); then
        (( idx++ ))
        printf "  %2d) Salvar última configuração como preset nomeado\n" "$idx"
        actions+=("save_last:")
    fi
    if (( ${#pfiles[@]} > 0 )); then
        (( idx++ ))
        printf "  %2d) Remover um preset nomeado\n" "$idx"
        actions+=("delete:")
    fi
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    local act="${actions[$((REPLY_NUM - 1))]}"
    local kind="${act%%:*}"
    local arg="${act#*:}"

    case "$kind" in
        last)
            load_last_custom_config || { print_error "Erro ao carregar última configuração."; return 2; }
            return 0
            ;;
        use)
            load_named_preset "$arg" || { print_error "Erro ao carregar preset '${arg}'."; return 2; }
            return 0
            ;;
        save_last)
            local new_name=""
            while true; do
                printf "%s" "${C_BOLD}Nome para o preset (ex.: vhs, aula-leve; 0=voltar): ${C_RESET}"
                if ! IFS= read -r new_name; then return 2; fi
                new_name="${new_name//[[:space:]]/}"
                [[ "$new_name" == "0" || -z "$new_name" ]] && return 2
                if validate_safe_name "$new_name"; then
                    break
                fi
                print_error "Nome inválido '${new_name}'. Use letras, números, '.', '_' ou '-'."
            done
            if load_last_custom_config; then
                save_named_preset "$new_name"
            fi
            return 2
            ;;
        delete)
            echo ""
            local di=0
            for f in "${pfiles[@]}"; do
                (( di++ ))
                printf "  %2d) %s\n" "$di" "$(basename "$f" .conf)"
            done
            echo "   0) Cancelar"
            prompt_number "Escolha o preset a remover [1-${di}, 0=cancelar]: " 1 "$di" 1 || return 2
            [[ "$REPLY_NUM" == "0" ]] && return 2
            local del_file="${pfiles[$((REPLY_NUM - 1))]}"
            local del_name
            del_name="$(basename "$del_file" .conf)"
            rm -f -- "$del_file" && print_ok "Preset '${del_name}' removido."
            return 2
            ;;
    esac
    return 2
}

# ------------------------------------------------------------------------------
# Utilitários de nome de arquivo e cálculos dinâmicos de bitrate
# ------------------------------------------------------------------------------
configure_cli_output() {
    local arg="$1"
    if [[ -z "$arg" ]]; then
        print_error "O caminho/nome de saída informado não pode ser vazio."
        exit 1
    fi

    if [[ -d "$arg" || "$arg" == */ ]]; then
        OUTPUT_DIR="$(realpath -m -- "$arg")"
        CLI_OUTPUT_NAME=""
        CLI_OUTPUT_SPECIFIED=0
        return 0
    fi

    local dir_part base_part
    dir_part="$(dirname -- "$arg")"
    base_part="$(basename -- "$arg")"

    if [[ -z "$base_part" || "$base_part" == "." || "$base_part" == ".." ]]; then
        OUTPUT_DIR="$(realpath -m -- "$arg")"
        CLI_OUTPUT_NAME=""
        CLI_OUTPUT_SPECIFIED=0
        return 0
    fi

    OUTPUT_DIR="$(realpath -m -- "$dir_part")"
    CLI_OUTPUT_NAME="$base_part"
    CLI_OUTPUT_SPECIFIED=1
}

container_to_muxer() {
    case "$1" in
        mp4)  echo "mp4" ;;
        mkv)  echo "matroska" ;;
        webm) echo "webm" ;;
        mpg)  echo "mpeg" ;;
        mov)  echo "mov" ;;
        avi)  echo "avi" ;;
        ogv)  echo "ogg" ;;
        *)    echo "$1" ;;
    esac
}

generate_unique_filename() {
    local raw_name="$1"
    local ext="$2"
    local base="$raw_name"

    if [[ "$base" == */* ]]; then
        base="${base##*/}"
        print_warn "Caminho ignorado na pergunta interativa: salvando na pasta de destino (${OUTPUT_DIR})."
    fi

    if [[ "${base,,}" == *".${ext,,}" ]]; then
        base="${base:0:${#base}-${#ext}-1}"
    fi

    if [[ -z "$base" || "$base" == "." || "$base" == ".." ]]; then
        base="captura_$(date +%Y-%m-%d_%H-%M-%S)"
    fi

    # Modo segmentado (--split): usa padrão base_%03d.ext evitando colisão com base_000.ext
    if [[ -n "$CLI_SPLIT_SEC" ]]; then
        if [[ "$base" == *%* ]]; then
            base="${base//%/_}"
            print_warn "Caractere '%' substituído por '_' no prefixo de segmentos."
        fi
        local prefix="${base}_"
        if [[ -e "${OUTPUT_DIR}/${prefix}000.${ext}" ]]; then
            local idx=1
            while [[ -e "${OUTPUT_DIR}/${base}_${idx}_000.${ext}" ]]; do
                (( idx++ ))
            done
            prefix="${base}_${idx}_"
            print_warn "Segmento '${base}_000.${ext}' já existe. Prefixo ajustado para '${prefix}%03d.${ext}'."
        fi
        CFG_SEGMENT_PREFIX="$prefix"
        CFG_OUTPUT_FILE="${prefix}%03d.${ext}"
        return 0
    fi

    CFG_SEGMENT_PREFIX=""
    local candidate="${base}.${ext}"
    if [[ ! -e "${OUTPUT_DIR}/${candidate}" ]]; then
        CFG_OUTPUT_FILE="$candidate"
        return 0
    fi

    local idx=1
    while [[ -e "${OUTPUT_DIR}/${base}_${idx}.${ext}" ]]; do
        (( idx++ ))
    done
    CFG_OUTPUT_FILE="${base}_${idx}.${ext}"
    print_warn "Arquivo '${candidate}' já existe. Nome ajustado para '${CFG_OUTPUT_FILE}'."
}

# Calcula fator de escala de bitrate em relação a 1920x1080 @ 30fps (escala ^0.75)
calc_res_fps_scale() {
    local res="$1"
    local fps="$2"
    local w="${res%x*}"
    local h="${res#*x}"
    LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$fps" '
        BEGIN {
            ratio = (w * h * fps) / (1920.0 * 1080.0 * 30.0)
            scale = exp(0.75 * log(ratio))
            if (scale < 0.15) scale = 0.15
            printf "%.4f", scale
        }
    '
}

codec_bitrate_factor() {
    case "$1" in
        h264)   echo "1.00" ;;
        h265)   echo "0.65" ;;
        av1)    echo "0.55" ;;
        vp9)    echo "0.65" ;;
        vp8)    echo "1.10" ;;
        mpeg4)  echo "1.35" ;;
        mpeg2)  echo "1.75" ;;
        theora) echo "1.20" ;;
        mjpeg)  echo "3.00" ;;
        *)      echo "1.00" ;;
    esac
}

calc_crf_bitrate_info() {
    local codec="$1"
    local level="$2"
    local res="$3"
    local fps="$4"
    local custom_val="${5:-}"

    local scale factor base_cap
    scale="$(calc_res_fps_scale "$res" "$fps")"
    factor="$(codec_bitrate_factor "$codec")"

    case "$level" in
        high) base_cap="16.0" ;;
        med)  base_cap="10.0" ;;
        low)  base_cap="5.0"  ;;
        custom)
            case "$codec" in
                h264|h265)
                    base_cap="$(LC_NUMERIC=C awk -v v="$custom_val" 'BEGIN { b = 10.0 * exp((22.0 - v) * 0.14); if (b < 2.0) b=2.0; if (b > 35.0) b=35.0; printf "%.2f", b }')"
                    ;;
                av1|vp9|vp8)
                    base_cap="$(LC_NUMERIC=C awk -v v="$custom_val" 'BEGIN { b = 10.0 * exp((30.0 - v) * 0.08); if (b < 2.0) b=2.0; if (b > 35.0) b=35.0; printf "%.2f", b }')"
                    ;;
                theora)
                    base_cap="$(LC_NUMERIC=C awk -v v="$custom_val" 'BEGIN { b = 4.0 + (v * 1.4); if (b < 2.0) b=2.0; printf "%.2f", b }')"
                    ;;
                *)
                    base_cap="$(LC_NUMERIC=C awk -v v="$custom_val" 'BEGIN { b = 26.0 / (1.0 + (v - 1.0) * 0.35); if (b < 2.0) b=2.0; if (b > 30.0) b=30.0; printf "%.2f", b }')"
                    ;;
            esac
            ;;
    esac

    LC_NUMERIC=C awk -v base="$base_cap" -v scale="$scale" -v factor="$factor" '
        BEGIN {
            cap = base * scale * factor
            if (cap < 0.8) cap = 0.8
            min_m = cap * 0.55
            max_m = cap * 0.90
            cap_k = int((cap * 1000.0) + 0.5)
            cap_k = int((cap_k + 50) / 100) * 100
            if (cap_k < 500) cap_k = 500
            cap_m = cap_k / 1000.0
            printf "%d|%.1f|%.1f|%.1f", cap_k, min_m, max_m, cap_m
        }
    '
}

bitrate_to_kbps() {
    local br="$1"
    LC_NUMERIC=C awk -v s="$br" '
        BEGIN {
            unit = tolower(substr(s, length(s), 1))
            val = substr(s, 1, length(s) - 1) + 0
            if (unit == "m") printf "%d", int(val * 1000 + 0.5)
            else if (unit == "k") printf "%d", int(val + 0.5)
            else printf "%d", int((s + 0) / 1000 + 0.5)
        }
    '
}

# ------------------------------------------------------------------------------
# Preview ao vivo (ffplay / pipeline ffmpeg -> ffplay)
# ------------------------------------------------------------------------------
run_live_preview() {
    local in_fmt="${TARGET_PREVIEW_INPUT_FMT:-$TARGET_DEFAULT_INPUT_FMT}"
    local res="${TARGET_PREVIEW_RES:-$TARGET_PRESET_FHD_RES}"
    local fps="${TARGET_PREVIEW_FPS:-$TARGET_PRESET_FPS}"
    local ar="${TARGET_AUDIO_SAMPLE_RATE:-48000}"
    local ac="${TARGET_AUDIO_CHANNELS:-2}"
    local win_name="${TARGET_NAME:-Placa USB}"

    print_section "Visualização ao Vivo (Preview)"
    echo "  Vídeo: ${VIDEO_DEV} (${in_fmt} ${res} @ ${fps}fps)"
    echo "  Áudio: ${AUDIO_DESC}"
    [[ -n "$CLI_DELAY_SEC" ]] && echo "  Delay: ${CLI_DELAY_RAW} (${CLI_DELAY_SEC}s)"
    [[ -n "$CLI_DURATION_SEC" ]] && echo "  Timer: ${CLI_DURATION_RAW} (${CLI_DURATION_SEC}s)"
    echo ""

    if (( AUDIO_AVAILABLE == 1 )); then
        local -a ff_cmd=(
            ffmpeg -hide_banner -loglevel warning
            -thread_queue_size 1024 -f v4l2 -timestamps mono2abs -input_format "$in_fmt" -video_size "$res" -framerate "$fps" -i "$VIDEO_DEV"
            -thread_queue_size 1024 -f "$AUDIO_BACKEND" -ar "$ar" -ac "$ac" -i "$AUDIO_INPUT"
        )
        [[ -n "$CLI_DURATION_SEC" ]] && ff_cmd+=(-t "$CLI_DURATION_SEC")
        if [[ "$in_fmt" == "mjpeg" || "$in_fmt" == "h264" ]]; then
            ff_cmd+=(-c:v copy)
        else
            ff_cmd+=(-vf "scale=min(1280\\,iw):-2:flags=fast_bilinear,format=yuv420p" -c:v rawvideo)
        fi
        ff_cmd+=(-c:a pcm_s16le -f nut pipe:1)

        local -a play_cmd=(
            ffplay -hide_banner -loglevel warning
            -window_title "Preview ${win_name} (${res} @ ${fps}fps)"
            -fflags nobuffer -flags low_delay -framedrop -
        )

        echo "${C_DIM}Comando:${C_RESET}"
        echo "  $(format_cmd "${ff_cmd[@]}") | $(format_cmd "${play_cmd[@]}")"
        echo ""

        if (( CLI_DRY_RUN == 1 )); then
            print_info "Modo --dry-run ativo: comando exibido sem iniciar visualização."
            return 0
        fi

        check_video_device_busy "$VIDEO_DEV" || return 1
        run_start_delay "$CLI_DELAY_SEC" "preview" || return 0

        print_info "Preview iniciado! Pressione ${C_BOLD}q${C_RESET} ou ${C_BOLD}Esc${C_RESET} na janela do vídeo (ou ${C_BOLD}Ctrl+C${C_RESET}) para encerrar."
        on_preview_int() { :; }
        trap on_preview_int INT TERM
        "${ff_cmd[@]}" </dev/null | "${play_cmd[@]}" || true
        trap - INT TERM
    else
        local -a play_cmd=(
            ffplay -hide_banner -loglevel warning
            -window_title "Preview ${win_name} (${res} @ ${fps}fps — sem áudio)"
            -f v4l2 -input_format "$in_fmt" -video_size "$res" -framerate "$fps"
            -fflags nobuffer -flags low_delay -framedrop
        )
        [[ -n "$CLI_DURATION_SEC" ]] && play_cmd+=(-t "$CLI_DURATION_SEC" -autoexit)
        play_cmd+=("$VIDEO_DEV")

        echo "${C_DIM}Comando:${C_RESET}"
        echo "  $(format_cmd "${play_cmd[@]}")"
        echo ""

        if (( CLI_DRY_RUN == 1 )); then
            print_info "Modo --dry-run ativo: comando exibido sem iniciar visualização."
            return 0
        fi

        check_video_device_busy "$VIDEO_DEV" || return 1
        run_start_delay "$CLI_DELAY_SEC" "preview" || return 0

        print_info "Preview iniciado (somente vídeo)! Pressione ${C_BOLD}q${C_RESET} ou ${C_BOLD}Esc${C_RESET} na janela (ou ${C_BOLD}Ctrl+C${C_RESET}) para encerrar."
        on_preview_int() { :; }
        trap on_preview_int INT TERM
        "${play_cmd[@]}" || true
        trap - INT TERM
    fi

    echo ""
    print_ok "Visualização encerrada."
}

# ------------------------------------------------------------------------------
# Montagem e execução do comando FFmpeg de gravação
# ------------------------------------------------------------------------------
reset_cfg() {
    CFG_LABEL=""
    CFG_VCODEC_ID=""
    CFG_VCODEC_NAME=""
    CFG_VENCODER=""
    CFG_CONTAINER=""
    CFG_ACODEC_ID=""
    CFG_ACODEC_NAME=""
    CFG_AENCODER=""
    CFG_INPUT_FMT="${TARGET_DEFAULT_INPUT_FMT:-yuyv422}"
    CFG_VIDEO_COPY=0
    CFG_RESOLUTION="${TARGET_PRESET_FHD_RES:-1920x1080}"
    CFG_FPS="${TARGET_PRESET_FPS:-30}"
    CFG_QUALITY_MODE=""
    CFG_CRF=""
    CFG_QV=""
    CFG_VBITRATE=""
    CFG_VMAXRATE=""
    CFG_VBUFSIZE=""
    CFG_SVT_MBR=""
    CFG_PRORES_PROFILE=""
    CFG_QUALITY_DESC=""
    CFG_ABITRATE=""
    CFG_ASAMPLE_RATE="${TARGET_AUDIO_SAMPLE_RATE:-48000}"
    CFG_ACHANNELS="${TARGET_AUDIO_CHANNELS:-2}"
    CFG_HW_MODE="$CLI_HW_MODE"
    CFG_HW_ACTIVE=""
    CFG_DEINTERLACE="$CLI_DEINTERLACE"
    CFG_AUDIO_OFFSET_SEC="$CLI_AUDIO_OFFSET_SEC"
    CFG_AUDIO_OFFSET_RAW="$CLI_AUDIO_OFFSET_RAW"
    CFG_AUDIO_GAIN="$CLI_AUDIO_GAIN"
    CFG_AUDIO_GAIN_RAW="$CLI_AUDIO_GAIN_RAW"
    CFG_AUDIO_GAIN_BOOST="$CLI_AUDIO_GAIN_BOOST"
    CFG_CROP="$CLI_CROP"
    CFG_ASPECT="$CLI_ASPECT"
    CFG_OUTPUT_FILE=""
    CFG_SEGMENT_PREFIX=""
}

build_ffmpeg_command() {
    FFMPEG_CMD=(ffmpeg -hide_banner -stats)

    # Inicialização de dispositivo de hardware (VA-API / QSV)
    case "$CFG_HW_ACTIVE" in
        vaapi)
            FFMPEG_CMD+=(-init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va)
            ;;
        qsv)
            FFMPEG_CMD+=(-init_hw_device qsv=hw:/dev/dri/renderD128 -filter_hw_device hw)
            ;;
    esac

    # Entrada de vídeo (V4L2) — mono2abs alinha relógio monotônico do kernel ao wallclock do PipeWire/ALSA
    FFMPEG_CMD+=(
        -thread_queue_size 1024
        -f v4l2
        -timestamps mono2abs
        -input_format "$CFG_INPUT_FMT"
        -video_size "$CFG_RESOLUTION"
        -framerate "$CFG_FPS"
        -i "$VIDEO_DEV"
    )

    # Entrada de áudio (PipeWire ou ALSA) se habilitado
    local use_audio=0
    if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]]; then
        use_audio=1
        if [[ -n "$CFG_AUDIO_OFFSET_SEC" ]]; then
            FFMPEG_CMD+=(-itsoffset "$CFG_AUDIO_OFFSET_SEC")
        fi
        FFMPEG_CMD+=(
            -thread_queue_size 1024
            -f "$AUDIO_BACKEND"
            -ar "${TARGET_AUDIO_SAMPLE_RATE:-48000}"
            -ac "${TARGET_AUDIO_CHANNELS:-2}"
            -i "$AUDIO_INPUT"
        )
    fi

    # Mapeamento explícito da Saída 1 (Arquivo / Segmentos)
    FFMPEG_CMD+=(-map 0:v:0)
    if (( use_audio == 1 )); then
        FFMPEG_CMD+=(-map 1:a:0)
    else
        FFMPEG_CMD+=(-an)
    fi

    # Duração programada (-t)
    if [[ -n "$CLI_DURATION_SEC" ]]; then
        FFMPEG_CMD+=(-t "$CLI_DURATION_SEC")
    fi

    # Filtros de vídeo (desentrelaçamento, recorte e upload VA-API)
    local -a vf_parts=()
    if (( CFG_DEINTERLACE == 1 )); then
        if (( CFG_VIDEO_COPY == 1 )); then
            print_warn "Desentrelaçamento (--deinterlace) ignorado no modo cópia direta (-c:v copy)."
        else
            vf_parts+=("bwdif=mode=0")
        fi
    fi
    if [[ -n "$CFG_CROP" ]]; then
        if (( CFG_VIDEO_COPY == 1 )); then
            print_warn "Recorte (--crop ${CFG_CROP}) ignorado no modo cópia direta (-c:v copy)."
        else
            local in_w="${CFG_RESOLUTION%x*}" in_h="${CFG_RESOLUTION#*x}"
            local cw ch cx=0 cy=0
            IFS=':' read -r cw ch cx cy <<< "$CFG_CROP"
            cx="${cx:-0}"; cy="${cy:-0}"
            if [[ "$in_w" =~ ^[0-9]+$ && "$in_h" =~ ^[0-9]+$ ]]; then
                if (( cx + cw > in_w || cy + ch > in_h )); then
                    print_error "Recorte (--crop ${CFG_CROP}) excede a resolução de captura (${CFG_RESOLUTION})."
                    return 1
                fi
            fi
            if (( (cw % 2 != 0 || ch % 2 != 0) )) && [[ "$CFG_VCODEC_ID" =~ ^(h264|h265|av1|vp9|vp8|mpeg4|mpeg2|theora)$ ]]; then
                print_warn "Recorte (${cw}x${ch}) tem dimensão ímpar; codecs yuv420p exigem largura e altura pares (considere ajustar para $(( cw - (cw % 2) )):$(( ch - (ch % 2) )))."
            fi
            vf_parts+=("crop=${CFG_CROP}")
        fi
    fi
    if [[ "$CFG_HW_ACTIVE" == "vaapi" ]]; then
        vf_parts+=("format=nv12" "hwupload")
    fi

    # Codificação de vídeo
    if (( CFG_VIDEO_COPY == 1 )); then
        FFMPEG_CMD+=(-c:v copy)
        if [[ -n "$CFG_ASPECT" ]]; then
            FFMPEG_CMD+=(-aspect "$CFG_ASPECT")
        fi
    else
        if (( ${#vf_parts[@]} > 0 )); then
            local vf_chain
            vf_chain="$(IFS=','; echo "${vf_parts[*]}")"
            FFMPEG_CMD+=(-vf "$vf_chain")
        fi

        if [[ -n "$CFG_ASPECT" ]]; then
            FFMPEG_CMD+=(-aspect "$CFG_ASPECT")
        fi

        FFMPEG_CMD+=(-c:v "$CFG_VENCODER")

        if [[ -n "$CFG_HW_ACTIVE" ]]; then
            # Parâmetros específicos de GPU (NVENC / VA-API / QSV)
            case "$CFG_HW_ACTIVE" in
                nvenc)
                    FFMPEG_CMD+=(-pix_fmt yuv420p -preset p4)
                    if [[ "$CFG_VCODEC_ID" == "h265" && ( "$CFG_CONTAINER" == "mp4" || "$CFG_CONTAINER" == "mov" ) ]]; then
                        FFMPEG_CMD+=(-tag:v hvc1)
                    fi
                    case "$CFG_QUALITY_MODE" in
                        crf)
                            FFMPEG_CMD+=(-rc vbr -cq "$CFG_CRF")
                            if [[ -n "$CFG_VMAXRATE" ]]; then
                                FFMPEG_CMD+=(-maxrate "$CFG_VMAXRATE" -bufsize "${CFG_VBUFSIZE:-$CFG_VMAXRATE}")
                            fi
                            ;;
                        bitrate)
                            FFMPEG_CMD+=(-b:v "$CFG_VBITRATE")
                            ;;
                    esac
                    ;;
                vaapi)
                    if [[ "$CFG_VCODEC_ID" == "h265" && ( "$CFG_CONTAINER" == "mp4" || "$CFG_CONTAINER" == "mov" ) ]]; then
                        FFMPEG_CMD+=(-tag:v hvc1)
                    fi
                    case "$CFG_QUALITY_MODE" in
                        crf)
                            FFMPEG_CMD+=(-rc_mode CQP -qp "$CFG_CRF")
                            ;;
                        qv)
                            FFMPEG_CMD+=(-global_quality "$CFG_QV")
                            ;;
                        bitrate)
                            FFMPEG_CMD+=(-b:v "$CFG_VBITRATE")
                            ;;
                    esac
                    ;;
                qsv)
                    FFMPEG_CMD+=(-pix_fmt nv12)
                    if [[ "$CFG_VCODEC_ID" == "h265" && ( "$CFG_CONTAINER" == "mp4" || "$CFG_CONTAINER" == "mov" ) ]]; then
                        FFMPEG_CMD+=(-tag:v hvc1)
                    fi
                    case "$CFG_QUALITY_MODE" in
                        crf)
                            FFMPEG_CMD+=(-global_quality "$CFG_CRF")
                            if [[ -n "$CFG_VMAXRATE" ]]; then
                                FFMPEG_CMD+=(-maxrate "$CFG_VMAXRATE")
                            fi
                            ;;
                        qv)
                            FFMPEG_CMD+=(-global_quality "$CFG_QV")
                            ;;
                        bitrate)
                            FFMPEG_CMD+=(-b:v "$CFG_VBITRATE")
                            ;;
                    esac
                    ;;
            esac
        else
            # Parâmetros de CPU (software)
            case "$CFG_VCODEC_ID" in
                h264|av1|vp9|vp8|mpeg4|mpeg2|theora)
                    FFMPEG_CMD+=(-pix_fmt yuv420p)
                    ;;
                h265)
                    FFMPEG_CMD+=(-pix_fmt yuv420p)
                    if [[ "$CFG_CONTAINER" == "mp4" || "$CFG_CONTAINER" == "mov" ]]; then
                        FFMPEG_CMD+=(-tag:v hvc1)
                    fi
                    ;;
                mjpeg)
                    FFMPEG_CMD+=(-pix_fmt yuv420p -color_range pc)
                    ;;
                prores)
                    FFMPEG_CMD+=(-profile:v "$CFG_PRORES_PROFILE" -pix_fmt yuv422p10le)
                    ;;
                ffv1)
                    FFMPEG_CMD+=(-level 3 -g 1 -slices 4)
                    ;;
                huffyuv|utvideo|rawvideo)
                    ;;
            esac

            case "$CFG_VCODEC_ID" in
                h264)
                    FFMPEG_CMD+=(-preset veryfast)
                    ;;
                h265)
                    FFMPEG_CMD+=(-preset ultrafast)
                    ;;
                av1)
                    FFMPEG_CMD+=(-preset 8)
                    ;;
                vp9)
                    FFMPEG_CMD+=(-deadline realtime -cpu-used 8 -row-mt 1)
                    ;;
                vp8)
                    FFMPEG_CMD+=(-deadline realtime -cpu-used 8)
                    ;;
            esac

            case "$CFG_QUALITY_MODE" in
                crf)
                    case "$CFG_VCODEC_ID" in
                        h264|h265)
                            FFMPEG_CMD+=(-crf "$CFG_CRF")
                            if [[ -n "$CFG_VMAXRATE" ]]; then
                                FFMPEG_CMD+=(-maxrate "$CFG_VMAXRATE" -bufsize "$CFG_VBUFSIZE")
                            fi
                            ;;
                        av1)
                            FFMPEG_CMD+=(-crf "$CFG_CRF")
                            if [[ -n "$CFG_SVT_MBR" ]]; then
                                FFMPEG_CMD+=(-svtav1-params "mbr=${CFG_SVT_MBR}")
                            fi
                            ;;
                        vp9|vp8)
                            if [[ -n "$CFG_VMAXRATE" ]]; then
                                FFMPEG_CMD+=(-crf "$CFG_CRF" -b:v "$CFG_VMAXRATE")
                            else
                                FFMPEG_CMD+=(-crf "$CFG_CRF" -b:v 0)
                            fi
                            ;;
                    esac
                    ;;
                qv)
                    FFMPEG_CMD+=(-q:v "$CFG_QV")
                    if [[ "$CFG_VCODEC_ID" == "mpeg2" && -n "$CFG_VMAXRATE" ]]; then
                        FFMPEG_CMD+=(-maxrate "$CFG_VMAXRATE" -bufsize "$CFG_VBUFSIZE")
                    fi
                    ;;
                bitrate)
                    FFMPEG_CMD+=(-b:v "$CFG_VBITRATE")
                    if [[ "$CFG_VCODEC_ID" == "mpeg2" ]]; then
                        FFMPEG_CMD+=(-maxrate "$CFG_VMAXRATE" -bufsize "$CFG_VBUFSIZE")
                    fi
                    ;;
                prores|lossless|copy)
                    ;;
            esac
        fi
    fi

    # Codificação de áudio (Saída 1)
    if (( use_audio == 1 )); then
        if [[ -n "$CFG_AUDIO_GAIN" ]]; then
            local af_chain="volume=${CFG_AUDIO_GAIN}"
            if (( CFG_AUDIO_GAIN_BOOST == 1 )); then
                af_chain+=",alimiter=limit=0.95"
            fi
            FFMPEG_CMD+=(-af "$af_chain")
        fi
        FFMPEG_CMD+=(-c:a "$CFG_AENCODER" -ar "$CFG_ASAMPLE_RATE" -ac "$CFG_ACHANNELS")
        if [[ -n "$CFG_ABITRATE" ]]; then
            FFMPEG_CMD+=(-b:a "$CFG_ABITRATE")
        fi
    fi

    # Opções de container / segmentação (Saída 1)
    if [[ -n "$CLI_SPLIT_SEC" ]]; then
        local seg_muxer
        seg_muxer="$(container_to_muxer "$CFG_CONTAINER")"
        FFMPEG_CMD+=(-f segment -segment_time "$CLI_SPLIT_SEC" -reset_timestamps 1 -segment_format "$seg_muxer")
        if [[ "$CFG_CONTAINER" == "mp4" || "$CFG_CONTAINER" == "mov" ]]; then
            FFMPEG_CMD+=(-segment_format_options movflags=+faststart)
        fi
    else
        case "$CFG_CONTAINER" in
            mp4|mov)
                FFMPEG_CMD+=(-movflags +faststart)
                ;;
            mpg)
                FFMPEG_CMD+=(-f mpeg)
                ;;
        esac
    fi

    FFMPEG_CMD+=("${OUTPUT_DIR}/${CFG_OUTPUT_FILE}")

    # Saída 2 (Preview simultâneo via pipe -> ffplay), se ativado
    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        FFMPEG_CMD+=(-map 0:v:0)
        if (( use_audio == 1 )); then
            FFMPEG_CMD+=(-map 1:a:0)
        else
            FFMPEG_CMD+=(-an)
        fi
        if [[ -n "$CLI_DURATION_SEC" ]]; then
            FFMPEG_CMD+=(-t "$CLI_DURATION_SEC")
        fi
        if [[ "$CFG_INPUT_FMT" == "mjpeg" || "$CFG_INPUT_FMT" == "h264" ]]; then
            FFMPEG_CMD+=(-c:v copy)
        else
            # Reduz a resolução apenas no fluxo de preview (~12x menos banda/RAM que 1080p YUYV bruto)
            FFMPEG_CMD+=(-vf "scale=min(640\\,iw):-2:flags=fast_bilinear,format=yuv420p" -c:v rawvideo)
        fi
        if (( use_audio == 1 )); then
            FFMPEG_CMD+=(-c:a pcm_s16le)
        fi
        FFMPEG_CMD+=(-f nut pipe:1)
    fi
}

execute_recording() {
    # Resolve aceleração por hardware antes de validar/montar comando
    resolve_hw_acceleration

    # Em modo real (não dry-run), garante pasta de destino e permissão de escrita
    if (( CLI_DRY_RUN == 0 )); then
        if [[ ! -d "$OUTPUT_DIR" ]]; then
            if ! mkdir -p -- "$OUTPUT_DIR" 2>/dev/null; then
                print_error "Não foi possível criar a pasta de destino: ${OUTPUT_DIR}"
                return 1
            fi
            print_info "Pasta de destino criada: ${OUTPUT_DIR}"
        fi

        if [[ ! -w "$OUTPUT_DIR" ]]; then
            print_error "Sem permissão de escrita na pasta de destino: ${OUTPUT_DIR}"
            echo "Execute o script a partir de uma pasta com permissão de gravação ou informe outro caminho." >&2
            return 1
        fi
    fi

    # Garante que o arquivo final tem nome único (usando nome da linha de comando, se informado)
    if [[ -z "$CFG_OUTPUT_FILE" ]]; then
        generate_unique_filename "$CLI_OUTPUT_NAME" "$CFG_CONTAINER"
    fi

    # Checa disponibilidade dos encoders antes de rodar
    if (( CFG_VIDEO_COPY == 0 )) && ! has_encoder "$CFG_VENCODER"; then
        print_error "Encoder de vídeo '${CFG_VENCODER}' não está disponível no ffmpeg instalado."
        return 1
    fi
    if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]] && ! has_encoder "$CFG_AENCODER"; then
        print_error "Encoder de áudio '${CFG_AENCODER}' não está disponível no ffmpeg instalado."
        return 1
    fi

    declare -a FFMPEG_CMD=()
    build_ffmpeg_command || return 1

    local -a PLAY_CMD=()
    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        PLAY_CMD=(
            ffplay -hide_banner -loglevel warning
            -window_title "Gravando + Preview (${CFG_RESOLUTION} @ ${CFG_FPS}fps)"
            -fflags nobuffer -flags low_delay -framedrop -
        )
    fi

    local ch_label="Estéreo (2ch)"
    [[ "$CFG_ACHANNELS" == "1" ]] && ch_label="Mono (1ch)"

    print_section "Resumo da Captura"
    echo "  Modo:        ${C_BOLD}${CFG_LABEL}${C_RESET}"
    echo "  Dispositivo: ${VIDEO_DEV} (entrada ${CFG_INPUT_FMT})"
    echo "  Vídeo:       ${CFG_VCODEC_NAME} | ${CFG_RESOLUTION} @ ${CFG_FPS}fps | ${CFG_QUALITY_DESC}"
    if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]]; then
        if [[ -n "$CFG_ABITRATE" ]]; then
            echo "  Áudio:       ${CFG_ACODEC_NAME} ${CFG_ABITRATE} | ${CFG_ASAMPLE_RATE} Hz, ${TARGET_AUDIO_BITS:-16}-bit PCM in, ${ch_label}"
        else
            echo "  Áudio:       ${CFG_ACODEC_NAME} (sem perdas) | ${CFG_ASAMPLE_RATE} Hz, ${ch_label}"
        fi
        echo "  Fonte áudio: ${AUDIO_DESC}"
    else
        echo "  Áudio:       Sem áudio"
    fi

    local -a extras=()
    (( CFG_DEINTERLACE == 1 && CFG_VIDEO_COPY == 0 )) && extras+=("Desentrelaçamento (bwdif)")
    [[ -n "$CFG_CROP" && "$CFG_VIDEO_COPY" == "0" ]] && extras+=("Recorte (crop=${CFG_CROP})")
    [[ -n "$CFG_ASPECT" ]] && extras+=("Proporção (${CFG_ASPECT})")
    [[ -n "$CFG_AUDIO_GAIN" ]] && extras+=("Ganho áudio ${CFG_AUDIO_GAIN_RAW:-$CFG_AUDIO_GAIN}$( (( CFG_AUDIO_GAIN_BOOST == 1 )) && echo ' + limiter' )")
    [[ -n "$CFG_AUDIO_OFFSET_SEC" ]] && extras+=("Offset áudio ${CFG_AUDIO_OFFSET_RAW} (${CFG_AUDIO_OFFSET_SEC}s)")
    [[ -n "$CLI_DELAY_SEC" ]] && extras+=("Delay inicial ${CLI_DELAY_RAW} (${CLI_DELAY_SEC}s)")
    [[ -n "$CLI_DURATION_SEC" ]] && extras+=("Timer ${CLI_DURATION_RAW} (${CLI_DURATION_SEC}s)")
    [[ -n "$CLI_SPLIT_SEC" ]] && extras+=("Segmentos a cada ${CLI_SPLIT_RAW} (${CLI_SPLIT_SEC}s)")
    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        if [[ "$CFG_INPUT_FMT" == "mjpeg" || "$CFG_INPUT_FMT" == "h264" ]]; then
            extras+=("Preview simultâneo (ffplay copy)")
        else
            extras+=("Preview simultâneo leve (ffplay ≤640px)")
        fi
    fi
    if (( ${#extras[@]} > 0 )); then
        local extras_str
        extras_str="$(printf '%s; ' "${extras[@]}")"
        echo "  Extras:      ${C_CYAN}${extras_str%; }${C_RESET}"
    fi

    echo "  Container:   .${CFG_CONTAINER}"
    echo "  Saída:       ${C_GREEN}${OUTPUT_DIR}/${CFG_OUTPUT_FILE}${C_RESET}"
    show_disk_summary_for_recording
    check_realtime_performance_warning
    echo ""
    echo "${C_DIM}Comando FFmpeg:${C_RESET}"
    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        echo "  $(format_cmd "${FFMPEG_CMD[@]}") | $(format_cmd "${PLAY_CMD[@]}")"
    else
        echo "  $(format_cmd "${FFMPEG_CMD[@]}")"
    fi
    echo ""

    if (( CLI_DRY_RUN == 1 )); then
        print_info "Modo --dry-run ativo: nenhum arquivo foi gravado."
        return 0
    fi

    check_video_device_busy "$VIDEO_DEV" || return 1
    run_start_delay "$CLI_DELAY_SEC" "gravação" || return 0

    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        print_info "Iniciando gravação + preview! Feche a janela do preview (${C_BOLD}q${C_RESET}/${C_BOLD}Esc${C_RESET}) ou pressione ${C_BOLD}Ctrl+C${C_RESET} para encerrar."
    else
        print_info "Iniciando gravação agora! Pressione ${C_BOLD}q${C_RESET} (ou ${C_BOLD}Ctrl+C${C_RESET}) para encerrar com segurança."
    fi
    echo ""

    on_rec_signal() { :; }
    trap on_rec_signal INT TERM

    local rc=0
    if (( CLI_PREVIEW_WHILE_REC == 1 )); then
        "${FFMPEG_CMD[@]}" </dev/null | "${PLAY_CMD[@]}"
        rc="${PIPESTATUS[0]}"
    else
        "${FFMPEG_CMD[@]}"
        rc=$?
    fi

    trap - INT TERM
    echo ""

    local is_clean_stop=0
    if (( rc == 0 || rc == 255 || rc == 130 || rc == 143 )); then
        is_clean_stop=1
    elif (( CLI_PREVIEW_WHILE_REC == 1 )) && (( rc == 224 || rc == 141 )); then
        # EPIPE/SIGPIPE quando o usuário fecha a janela do ffplay (gravação finalizada com trailer íntegro)
        is_clean_stop=1
    fi

    # Relatório final (segmentado ou arquivo único)
    if [[ -n "$CLI_SPLIT_SEC" ]]; then
        local -a seg_files=()
        shopt -s nullglob
        seg_files=("${OUTPUT_DIR}/${CFG_SEGMENT_PREFIX}"*".${CFG_CONTAINER}")
        shopt -u nullglob

        if (( ${#seg_files[@]} > 0 )); then
            local total_bytes=0 sf sz
            for sf in "${seg_files[@]}"; do
                sz="$(stat -c%s "$sf" 2>/dev/null || echo 0)"
                total_bytes=$(( total_bytes + sz ))
            done
            local total_human
            total_human="$(format_bytes_human "$total_bytes")"
            if (( is_clean_stop == 1 )); then
                print_ok "Gravação segmentada finalizada (${#seg_files[@]} arquivo(s), total ${total_human})!"
            else
                print_warn "FFmpeg encerrou com código ${rc}, mas ${#seg_files[@]} segmento(s) foram gravados (total ${total_human}):"
            fi
            for sf in "${seg_files[@]}"; do
                sz="$(du -h "$sf" 2>/dev/null | awk '{print $1}')"
                echo "  - ${C_GREEN}${sf}${C_RESET} (${sz})"
            done
            show_post_recording_probe "${seg_files[0]}"
            (( is_clean_stop == 1 )) && send_desktop_notification "Gravação finalizada" "${#seg_files[@]} segmentos (${total_human})"
            (( is_clean_stop == 1 )) && return 0 || return "$rc"
        fi
    else
        local out_path="${OUTPUT_DIR}/${CFG_OUTPUT_FILE}"
        if [[ -f "$out_path" ]]; then
            local size_bytes size_human
            size_bytes="$(stat -c%s "$out_path" 2>/dev/null || echo 0)"
            size_human="$(du -h "$out_path" 2>/dev/null | awk '{print $1}')"
            if (( size_bytes > 0 )); then
                if (( is_clean_stop == 1 )); then
                    print_ok "Gravação finalizada com sucesso!"
                    echo "  Arquivo: ${C_GREEN}${out_path}${C_RESET}"
                    echo "  Tamanho: ${C_BOLD}${size_human}${C_RESET} (${size_bytes} bytes)"
                    show_post_recording_probe "$out_path"
                    send_desktop_notification "Gravação finalizada" "${CFG_OUTPUT_FILE} (${size_human})"
                    return 0
                else
                    print_warn "FFmpeg encerrou com erro (código ${rc}), mas um arquivo parcial foi gravado:"
                    echo "  Arquivo: ${C_YELLOW}${out_path}${C_RESET}"
                    echo "  Tamanho: ${C_BOLD}${size_human}${C_RESET} (${size_bytes} bytes)"
                    show_post_recording_probe "$out_path"
                    return "$rc"
                fi
            fi
        fi
    fi

    if (( is_clean_stop == 0 )); then
        print_error "FFmpeg encerrou com código ${rc} e nenhum arquivo válido foi produzido."
        return "$rc"
    fi
    print_warn "Gravação encerrada sem dados gravados."
    return 0
}

# ------------------------------------------------------------------------------
# Presets (Menu Principal — Seção 5.1)
# ------------------------------------------------------------------------------
run_preset() {
    local choice="$1"
    reset_cfg

    local def_fmt="${TARGET_DEFAULT_INPUT_FMT:-yuyv422}"
    local fhd_res="${TARGET_PRESET_FHD_RES:-1920x1080}"
    local hd_res="${TARGET_PRESET_HD_RES:-1280x720}"
    local base_fps="${TARGET_PRESET_FPS:-30}"

    CFG_ASAMPLE_RATE="${TARGET_AUDIO_SAMPLE_RATE:-48000}"
    CFG_ACHANNELS="${TARGET_AUDIO_CHANNELS:-2}"

    case "$choice" in
        1)
            CFG_LABEL="Preset 1 — Full HD Universal"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$fhd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="h264"; CFG_VCODEC_NAME="H.264 (AVC)"; CFG_VENCODER="libx264"
            CFG_QUALITY_MODE="crf"; CFG_CRF="20"; CFG_VMAXRATE="12M"; CFG_VBUFSIZE="24M"
            CFG_QUALITY_DESC="CRF 20 (teto 12M, ~8–12 Mbps)"
            CFG_ACODEC_ID="aac"; CFG_ACODEC_NAME="AAC"; CFG_AENCODER="aac"; CFG_ABITRATE="192k"
            CFG_CONTAINER="mp4"
            ;;
        2)
            CFG_LABEL="Preset 2 — HD Compacto"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$hd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="h264"; CFG_VCODEC_NAME="H.264 (AVC)"; CFG_VENCODER="libx264"
            CFG_QUALITY_MODE="crf"; CFG_CRF="22"; CFG_VMAXRATE="5M"; CFG_VBUFSIZE="10M"
            CFG_QUALITY_DESC="CRF 22 (teto 5M, ~3–5 Mbps)"
            CFG_ACODEC_ID="aac"; CFG_ACODEC_NAME="AAC"; CFG_AENCODER="aac"; CFG_ABITRATE="128k"
            CFG_CONTAINER="mp4"
            ;;
        3)
            CFG_LABEL="Preset 3 — Full HD Seguro"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$fhd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="h264"; CFG_VCODEC_NAME="H.264 (AVC)"; CFG_VENCODER="libx264"
            CFG_QUALITY_MODE="crf"; CFG_CRF="19"; CFG_VMAXRATE="14M"; CFG_VBUFSIZE="28M"
            CFG_QUALITY_DESC="CRF 19 (teto 14M, ~9–14 Mbps)"
            CFG_ACODEC_ID="aac"; CFG_ACODEC_NAME="AAC"; CFG_AENCODER="aac"; CFG_ABITRATE="256k"
            CFG_CONTAINER="mkv"
            ;;
        4)
            CFG_LABEL="Preset 4 — Full HD Alta Eficiência"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$fhd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="h265"; CFG_VCODEC_NAME="H.265 (HEVC)"; CFG_VENCODER="libx265"
            CFG_QUALITY_MODE="crf"; CFG_CRF="23"; CFG_VMAXRATE="8M"; CFG_VBUFSIZE="16M"
            CFG_QUALITY_DESC="CRF 23 (teto 8M, ~5–8 Mbps)"
            CFG_ACODEC_ID="opus"; CFG_ACODEC_NAME="Opus"; CFG_AENCODER="libopus"; CFG_ABITRATE="192k"
            CFG_ASAMPLE_RATE="48000"
            CFG_CONTAINER="mkv"
            ;;
        5)
            CFG_LABEL="Preset 5 — HD Alta Eficiência"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$hd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="h265"; CFG_VCODEC_NAME="H.265 (HEVC)"; CFG_VENCODER="libx265"
            CFG_QUALITY_MODE="crf"; CFG_CRF="24"; CFG_VMAXRATE="3500k"; CFG_VBUFSIZE="7000k"
            CFG_QUALITY_DESC="CRF 24 (teto 3,5M, ~2–3,5 Mbps)"
            CFG_ACODEC_ID="aac"; CFG_ACODEC_NAME="AAC"; CFG_AENCODER="aac"; CFG_ABITRATE="128k"
            CFG_CONTAINER="mp4"
            ;;
        6)
            CFG_LABEL="Preset 6 — Full HD Web"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$fhd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="vp9"; CFG_VCODEC_NAME="VP9"; CFG_VENCODER="libvpx-vp9"
            CFG_QUALITY_MODE="crf"; CFG_CRF="30"; CFG_VMAXRATE="8M"
            CFG_QUALITY_DESC="CRF 30 Constrained Quality (teto 8M, ~5–8 Mbps)"
            CFG_ACODEC_ID="opus"; CFG_ACODEC_NAME="Opus"; CFG_AENCODER="libopus"; CFG_ABITRATE="192k"
            CFG_ASAMPLE_RATE="48000"
            CFG_CONTAINER="webm"
            ;;
        7)
            CFG_LABEL="Preset 7 — HD Web"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$hd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="vp9"; CFG_VCODEC_NAME="VP9"; CFG_VENCODER="libvpx-vp9"
            CFG_QUALITY_MODE="crf"; CFG_CRF="32"; CFG_VMAXRATE="4M"
            CFG_QUALITY_DESC="CRF 32 Constrained Quality (teto 4M, ~2–4 Mbps)"
            CFG_ACODEC_ID="opus"; CFG_ACODEC_NAME="Opus"; CFG_AENCODER="libopus"; CFG_ABITRATE="128k"
            CFG_ASAMPLE_RATE="48000"
            CFG_CONTAINER="webm"
            ;;
        8)
            CFG_LABEL="Preset 8 — Full HD Clássico"
            CFG_INPUT_FMT="$def_fmt"
            CFG_RESOLUTION="$fhd_res"
            CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
            CFG_VCODEC_ID="mpeg2"; CFG_VCODEC_NAME="MPEG-2"; CFG_VENCODER="mpeg2video"
            CFG_QUALITY_MODE="bitrate"; CFG_VBITRATE="12M"; CFG_VMAXRATE="15M"; CFG_VBUFSIZE="6M"
            CFG_QUALITY_DESC="Bitrate alvo 12M (maxrate 15M, bufsize 6M)"
            CFG_ACODEC_ID="mp3"; CFG_ACODEC_NAME="MP3"; CFG_AENCODER="libmp3lame"; CFG_ABITRATE="256k"
            CFG_CONTAINER="mpg"
            ;;
        9)
            CFG_LABEL="Preset 9 — Full HD Edição / CPU Leve"
            if target_has_input_fmt "mjpeg"; then
                CFG_INPUT_FMT="mjpeg"
                CFG_RESOLUTION="$(pick_best_res_for_fmt "mjpeg" "$fhd_res" 2073600)"
                CFG_FPS="$(pick_best_fps_for_mode "mjpeg" "$CFG_RESOLUTION" "$base_fps")"
                CFG_VCODEC_ID="mjpeg"; CFG_VCODEC_NAME="MJPEG (copy nativo)"; CFG_VENCODER="copy"
                CFG_VIDEO_COPY=1
                CFG_QUALITY_MODE="copy"
                CFG_QUALITY_DESC="Cópia direta da placa (sem recodificação)"
            elif target_has_input_fmt "h264"; then
                CFG_INPUT_FMT="h264"
                CFG_RESOLUTION="$(pick_best_res_for_fmt "h264" "$fhd_res" 2073600)"
                CFG_FPS="$(pick_best_fps_for_mode "h264" "$CFG_RESOLUTION" "$base_fps")"
                CFG_VCODEC_ID="h264"; CFG_VCODEC_NAME="H.264 (copy nativo)"; CFG_VENCODER="copy"
                CFG_VIDEO_COPY=1
                CFG_QUALITY_MODE="copy"
                CFG_QUALITY_DESC="Cópia direta da placa (sem recodificação)"
            else
                CFG_INPUT_FMT="$def_fmt"
                CFG_RESOLUTION="$fhd_res"
                CFG_FPS="$(pick_best_fps_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" "$base_fps")"
                CFG_VCODEC_ID="mjpeg"; CFG_VCODEC_NAME="MJPEG"; CFG_VENCODER="mjpeg"
                CFG_VIDEO_COPY=0
                CFG_QUALITY_MODE="qv"; CFG_QV="3"
                CFG_QUALITY_DESC="-q:v 3 (edição rápida — placa sem MJPEG nativo)"
            fi
            CFG_ACODEC_ID="aac"; CFG_ACODEC_NAME="AAC"; CFG_AENCODER="aac"; CFG_ABITRATE="256k"
            CFG_CONTAINER="mkv"
            ;;
        *)
            return 1
            ;;
    esac

    if [[ -n "$CLI_SAVE_PRESET" ]]; then
        save_named_preset "$CLI_SAVE_PRESET" || true
    fi

    execute_recording
}

# ------------------------------------------------------------------------------
# Modo Personalizado — Passo a passo adaptativo (Seção 6)
# Retorna 0 se gravou, 2 se usuário pediu 0 (voltar ao menu principal)
# ------------------------------------------------------------------------------
custom_step_video_codec() {
    print_section "Personalizado [1/${CUSTOM_TOTAL_STEPS}] — Codec de Vídeo"

    local mpeg4_enc="mpeg4"
    has_encoder "libxvid" && mpeg4_enc="libxvid"

    local -a candidates=(
        "h264|H.264 (AVC)|libx264|Modernos / Uso geral e Web|Máxima compatibilidade e ótima eficiência"
        "h265|H.265 (HEVC)|libx265|Modernos / Uso geral e Web|Alta compressão (~35% menor que H.264)"
        "av1|AV1 (SVT-AV1)|libsvtav1|Modernos / Uso geral e Web|Padrão aberto de nova geração (altíssima eficiência)"
        "vp9|VP9|libvpx-vp9|Modernos / Uso geral e Web|Padrão aberto otimizado para web"
        "vp8|VP8|libvpx|Modernos / Uso geral e Web|Padrão aberto clássico leve para WebM/MKV"
        "mpeg4|MPEG-4 / Xvid|${mpeg4_enc}|Clássicos / Legado e Edição|Compatibilidade legada leve"
        "mpeg2|MPEG-2|mpeg2video|Clássicos / Legado e Edição|Padrão clássico broadcast / .mpg"
        "mjpeg|MJPEG|mjpeg|Clássicos / Legado e Edição|Edição ágil (permite copy direto se entrada MJPG)"
        "prores|Apple ProRes|prores_ks|Clássicos / Legado e Edição|Edição profissional (Proxy, LT, Standard, HQ)"
        "theora|Theora|libtheora|Clássicos / Legado e Edição|Codec livre clássico (.ogv / .mkv)"
        "ffv1|FFV1 (Lossless)|ffv1|Sem perdas (Lossless) / Captura bruta|Arquivamento sem perdas comprimido"
        "huffyuv|HuffYUV (Lossless)|huffyuv|Sem perdas (Lossless) / Captura bruta|Sem perdas ultrarrápido com baixa CPU"
        "utvideo|Ut Video (Lossless)|utvideo|Sem perdas (Lossless) / Captura bruta|Sem perdas otimizado para edição"
        "rawvideo|Raw Video (Sem compressão)|rawvideo|Sem perdas (Lossless) / Captura bruta|Vídeo bruto sem compressão (copy se YUYV)"
    )

    local -a opts=()
    local last_cat=""
    local entry id name enc cat desc idx=0

    for entry in "${candidates[@]}"; do
        IFS='|' read -r id name enc cat desc <<< "$entry"
        if has_encoder "$enc"; then
            (( idx++ ))
            opts+=("$entry")
            if [[ "$cat" != "$last_cat" ]]; then
                echo "  ${C_DIM}-- ${cat} --${C_RESET}"
                last_cat="$cat"
            fi
            printf "  %2d) %-28s ${C_DIM}[%s] — %s${C_RESET}\n" "$idx" "$name" "$enc" "$desc"
        fi
    done

    if (( idx == 0 )); then
        print_error "Nenhum encoder de vídeo compatível foi encontrado no ffmpeg."
        return 2
    fi
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha o codec de vídeo [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    IFS='|' read -r CFG_VCODEC_ID CFG_VCODEC_NAME CFG_VENCODER _ _ <<< "${opts[$((REPLY_NUM - 1))]}"
    return 0
}

custom_step_container() {
    print_section "Personalizado [2/${CUSTOM_TOTAL_STEPS}] — Container / Extensão (para ${CFG_VCODEC_NAME})"

    local -a containers=()
    case "$CFG_VCODEC_ID" in
        h264|h265)
            containers=("mkv|Matroska — versátil e resistente a interrupções" "mp4|MP4 — máxima compatibilidade (TVs, celulares, editores)" "mov|QuickTime MOV — edição e ecossistema Apple")
            ;;
        av1)
            containers=("mkv|Matroska — versátil e resistente a interrupções" "mp4|MP4 — ampla compatibilidade moderna" "webm|WebM — padrão aberto para web")
            ;;
        vp9)
            containers=("mkv|Matroska — versátil e resistente a interrupções" "webm|WebM — padrão aberto para web" "mp4|MP4 — suporte moderno")
            ;;
        vp8)
            containers=("webm|WebM — padrão aberto para web" "mkv|Matroska — versátil e resistente a interrupções")
            ;;
        mpeg4)
            containers=("mkv|Matroska — versátil" "mp4|MP4 — ampla compatibilidade" "avi|AVI — compatibilidade clássica Xvid" "mov|QuickTime MOV")
            ;;
        mpeg2)
            containers=("mpg|MPEG-PS (.mpg) — padrão clássico" "mkv|Matroska — versátil e resistente a interrupções")
            ;;
        mjpeg)
            containers=("mkv|Matroska — versátil e confiável" "mp4|MP4" "mov|QuickTime MOV — edição" "avi|AVI — edição clássica")
            ;;
        prores)
            containers=("mov|QuickTime MOV — padrão oficial Apple ProRes" "mkv|Matroska")
            ;;
        theora)
            containers=("ogv|Ogg Video (.ogv) — padrão Theora" "mkv|Matroska")
            ;;
        ffv1|huffyuv|utvideo|rawvideo)
            containers=("mkv|Matroska — recomendado para captura sem perdas" "avi|AVI — compatibilidade clássica de captura")
            ;;
    esac

    local idx=0 entry ext desc
    for entry in "${containers[@]}"; do
        (( idx++ ))
        IFS='|' read -r ext desc <<< "$entry"
        printf "  %2d) .%-5s ${C_DIM}— %s${C_RESET}\n" "$idx" "$ext" "$desc"
    done
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha o container [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    IFS='|' read -r CFG_CONTAINER _ <<< "${containers[$((REPLY_NUM - 1))]}"
    return 0
}

custom_step_audio_codec() {
    print_section "Personalizado [3/${CUSTOM_TOTAL_STEPS}] — Codec de Áudio (compatível com .${CFG_CONTAINER})"

    if (( AUDIO_AVAILABLE == 0 )); then
        print_warn "Sem fonte de áudio disponível: gravação definida automaticamente como 'Sem áudio'."
        CFG_ACODEC_ID="none"
        CFG_ACODEC_NAME="Sem áudio"
        CFG_AENCODER=""
        return 0
    fi

    local mp2_enc="mp2"
    has_encoder "libtwolame" && mp2_enc="libtwolame"

    declare -A audio_defs=(
        [aac]="aac|AAC|aac|Universal e equilibrado"
        [opus]="opus|Opus|libopus|Melhor qualidade/bitrate moderno (48 kHz)"
        [mp3]="mp3|MP3|libmp3lame|Compatibilidade clássica universal"
        [vorbis]="vorbis|Vorbis|libvorbis|Padrão aberto clássico"
        [ac3]="ac3|AC-3 (Dolby Digital)|ac3|Compatibilidade TVs / home theater"
        [eac3]="eac3|E-AC-3 (Dolby Digital Plus)|eac3|Evolução do AC-3"
        [mp2]="mp2|MP2 (MPEG Audio Layer II)|${mp2_enc}|Padrão broadcast / MPEG-2"
        [flac]="flac|FLAC (Lossless)|flac|Comprimido sem perdas"
        [alac]="alac|ALAC (Lossless)|alac|Apple Lossless sem perdas"
        [pcm16]="pcm16|PCM 16-bit (Sem compressão)|pcm_s16le|Áudio bruto 16-bit sem perdas"
        [pcm24]="pcm24|PCM 24-bit (Sem compressão)|pcm_s24le|Áudio bruto 24-bit sem perdas"
        [none]="none|Sem áudio|none|Capturar apenas o vídeo"
    )

    local -a allowed=()
    case "$CFG_CONTAINER" in
        mkv)  allowed=(aac opus mp3 vorbis ac3 eac3 mp2 flac alac pcm16 pcm24 none) ;;
        mp4)  allowed=(aac mp3 opus ac3 eac3 flac alac none) ;;
        webm) allowed=(opus vorbis none) ;;
        mpg)  allowed=(mp3 mp2 ac3 none) ;;
        mov)  allowed=(aac pcm16 pcm24 alac mp3 ac3 none) ;;
        avi)  allowed=(pcm16 mp3 ac3 none) ;;
        ogv)  allowed=(opus vorbis flac none) ;;
    esac

    local -a opts=()
    local key entry id name enc desc idx=0
    for key in "${allowed[@]}"; do
        entry="${audio_defs[$key]}"
        IFS='|' read -r id name enc desc <<< "$entry"
        if [[ "$id" == "none" ]] || has_encoder "$enc"; then
            (( idx++ ))
            opts+=("$entry")
            if [[ "$id" == "none" ]]; then
                printf "  %2d) %-28s ${C_DIM}— %s${C_RESET}\n" "$idx" "$name" "$desc"
            else
                printf "  %2d) %-28s ${C_DIM}[%s] — %s${C_RESET}\n" "$idx" "$name" "$enc" "$desc"
            fi
        fi
    done
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha o codec de áudio [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    IFS='|' read -r CFG_ACODEC_ID CFG_ACODEC_NAME CFG_AENCODER _ <<< "${opts[$((REPLY_NUM - 1))]}"
    return 0
}

custom_step_input_format() {
    print_section "Personalizado [4/${CUSTOM_TOTAL_STEPS}] — Formato de Captura da Placa (V4L2)"

    local -a fmts=()
    local f
    for f in $TARGET_INPUT_FORMATS; do
        fmts+=("$f")
    done

    if (( ${#fmts[@]} == 0 )); then
        fmts=("${TARGET_DEFAULT_INPUT_FMT:-yuyv422}")
    fi

    if (( ${#fmts[@]} == 1 )); then
        CFG_INPUT_FMT="${fmts[0]}"
        local info label desc
        info="$(describe_input_fmt "$CFG_INPUT_FMT")"
        IFS='|' read -r label desc <<< "$info"
        print_info "A placa suporta apenas o formato ${C_BOLD}${label}${C_RESET} (${desc}). Selecionado automaticamente."
    else
        local idx=0 info label desc extra
        for f in "${fmts[@]}"; do
            (( idx++ ))
            info="$(describe_input_fmt "$f")"
            IFS='|' read -r label desc <<< "$info"
            extra=""
            if [[ "$CFG_VCODEC_ID" == "rawvideo" ]] && is_uncompressed_input_fmt "$f"; then
                extra=" ${C_GREEN}(cópia direta sem recodificação — recomendado)${C_RESET}"
            elif [[ "$CFG_VCODEC_ID" == "mjpeg" && "$f" == "mjpeg" ]]; then
                extra=" ${C_GREEN}(permite cópia direta -c:v copy com CPU mínima)${C_RESET}"
            elif [[ "$CFG_VCODEC_ID" == "h264" && "$f" == "h264" ]]; then
                extra=" ${C_GREEN}(permite cópia direta -c:v copy com CPU mínima)${C_RESET}"
            elif [[ "$f" == "$TARGET_DEFAULT_INPUT_FMT" ]]; then
                extra=" ${C_GREEN}(padrão recomendado para esta placa)${C_RESET}"
            fi
            printf "  %2d) %-18s — %s%s\n" "$idx" "$label" "$desc" "$extra"
        done
        echo "   0) Voltar ao menu principal"

        prompt_number "Escolha o formato de entrada [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        CFG_INPUT_FMT="${fmts[$((REPLY_NUM - 1))]}"
    fi

    if [[ "$CFG_VCODEC_ID" == "mjpeg" && "$CFG_INPUT_FMT" == "mjpeg" ]]; then
        echo ""
        echo "  Deseja copiar o fluxo MJPEG direto da placa sem recodificar?"
        echo "   1) Sim — Cópia direta (-c:v copy, uso mínimo de CPU)"
        echo "   2) Não — Re-encodar MJPEG com controle de qualidade/bitrate"
        echo "   0) Voltar ao menu principal"
        prompt_number "Escolha [1-2, 0=voltar]: " 1 2 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        if [[ "$REPLY_NUM" == "1" ]]; then
            CFG_VIDEO_COPY=1
            CFG_VENCODER="copy"
            CFG_VCODEC_NAME="MJPEG (copy nativo)"
        fi
    elif [[ "$CFG_VCODEC_ID" == "h264" && "$CFG_INPUT_FMT" == "h264" ]]; then
        echo ""
        echo "  Deseja copiar o fluxo H.264 direto da placa sem recodificar?"
        echo "   1) Sim — Cópia direta (-c:v copy, uso mínimo de CPU)"
        echo "   2) Não — Re-encodar H.264 com controle de qualidade/bitrate"
        echo "   0) Voltar ao menu principal"
        prompt_number "Escolha [1-2, 0=voltar]: " 1 2 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        if [[ "$REPLY_NUM" == "1" ]]; then
            CFG_VIDEO_COPY=1
            CFG_VENCODER="copy"
            CFG_VCODEC_NAME="H.264 (copy nativo)"
        fi
    elif [[ "$CFG_VCODEC_ID" == "rawvideo" ]] && is_uncompressed_input_fmt "$CFG_INPUT_FMT"; then
        CFG_VIDEO_COPY=1
        CFG_VENCODER="copy"
        CFG_VCODEC_NAME="Raw Video ${CFG_INPUT_FMT^^} (copy nativo)"
        print_info "Entrada ${CFG_INPUT_FMT} com Raw Video: será usada cópia direta (-c:v copy) preservando o sinal bruto."
    fi

    return 0
}

custom_step_resolution() {
    print_section "Personalizado [5/${CUSTOM_TOTAL_STEPS}] — Resolução de Vídeo (Modos Nativos em ${CFG_INPUT_FMT})"

    local -a res_opts=()
    local r
    while IFS= read -r r; do
        [[ -n "$r" ]] && res_opts+=("$r")
    done < <(target_get_resolutions_for_fmt "$CFG_INPUT_FMT")

    if (( ${#res_opts[@]} == 0 )); then
        res_opts=("${TARGET_PRESET_FHD_RES:-1920x1080}")
    fi

    if (( ${#res_opts[@]} == 1 )); then
        CFG_RESOLUTION="${res_opts[0]}"
        print_info "A placa suporta exclusivamente ${C_BOLD}${CFG_RESOLUTION}${C_RESET} em ${CFG_INPUT_FMT}. Selecionado automaticamente."
        return 0
    fi

    local idx=0 desc fps_csv fps_note
    for r in "${res_opts[@]}"; do
        (( idx++ ))
        desc="$(describe_resolution "$r")"
        fps_csv="$(target_get_fps_csv_for_mode "$CFG_INPUT_FMT" "$r" 2>/dev/null || true)"
        fps_note=""
        if [[ -n "$fps_csv" && "$fps_csv" != *,* ]]; then
            fps_note=" — exclusivo ${fps_csv} fps"
        fi
        printf "  %2d) %-10s ${C_DIM}— %s%s${C_RESET}\n" "$idx" "$r" "$desc" "$fps_note"
    done
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha a resolução [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    CFG_RESOLUTION="${res_opts[$((REPLY_NUM - 1))]}"
    return 0
}

custom_step_fps() {
    print_section "Personalizado [6/${CUSTOM_TOTAL_STEPS}] — Taxa de Quadros (FPS)"

    local fps_csv
    fps_csv="$(target_get_fps_csv_for_mode "$CFG_INPUT_FMT" "$CFG_RESOLUTION" 2>/dev/null || true)"
    local -a fps_opts=()
    if [[ -n "$fps_csv" ]]; then
        IFS=',' read -r -a fps_opts <<< "$fps_csv"
    else
        fps_opts=("${TARGET_PRESET_FPS:-30}")
    fi

    if (( ${#fps_opts[@]} == 1 )); then
        CFG_FPS="${fps_opts[0]}"
        print_info "A placa suporta exclusivamente ${C_BOLD}${CFG_FPS} fps${C_RESET} em ${CFG_RESOLUTION} (${CFG_INPUT_FMT}). Selecionado automaticamente."
        return 0
    fi

    local idx=0 f
    for f in "${fps_opts[@]}"; do
        (( idx++ ))
        printf "  %2d) %s fps\n" "$idx" "$f"
    done
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha a taxa de quadros [1-${idx}, 0=voltar]: " 1 "$idx" 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    CFG_FPS="${fps_opts[$((REPLY_NUM - 1))]}"
    return 0
}

custom_step_video_quality() {
    print_section "Personalizado [7/${CUSTOM_TOTAL_STEPS}] — Qualidade / Taxa de Bits do Vídeo"

    if (( CFG_VIDEO_COPY == 1 )); then
        CFG_QUALITY_MODE="copy"
        CFG_QUALITY_DESC="Cópia direta da placa (bitrate determinado pelo hardware)"
        print_info "Etapa pulada: no modo cópia direta (-c:v copy), o bitrate é definido diretamente pela placa."
        return 0
    fi

    case "$CFG_VCODEC_ID" in
        ffv1|huffyuv|utvideo|rawvideo)
            CFG_QUALITY_MODE="lossless"
            CFG_QUALITY_DESC="Sem perdas (bitrate determinado pelo conteúdo)"
            print_info "Etapa pulada: ${CFG_VCODEC_NAME} grava sem perdas (bitrate variável conforme o sinal)."
            return 0
            ;;
    esac

    if [[ "$CFG_VCODEC_ID" == "prores" ]]; then
        local w="${CFG_RESOLUTION%x*}" h="${CFG_RESOLUTION#*x}"
        local lin_scale
        lin_scale="$(LC_NUMERIC=C awk -v w="$w" -v h="$h" -v fps="$CFG_FPS" 'BEGIN { printf "%.4f", (w*h*fps)/(1920.0*1080.0*30.0) }')"
        local b0 b1 b2 b3
        b0="$(LC_NUMERIC=C awk -v s="$lin_scale" 'BEGIN { printf "%.0f", 45 * s }')"
        b1="$(LC_NUMERIC=C awk -v s="$lin_scale" 'BEGIN { printf "%.0f", 102 * s }')"
        b2="$(LC_NUMERIC=C awk -v s="$lin_scale" 'BEGIN { printf "%.0f", 147 * s }')"
        b3="$(LC_NUMERIC=C awk -v s="$lin_scale" 'BEGIN { printf "%.0f", 220 * s }')"

        echo "   1) Proxy    (~${b0} Mbps típicos em ${CFG_RESOLUTION} @ ${CFG_FPS}fps)"
        echo "   2) LT       (~${b1} Mbps típicos em ${CFG_RESOLUTION} @ ${CFG_FPS}fps)"
        echo "   3) Standard (~${b2} Mbps típicos em ${CFG_RESOLUTION} @ ${CFG_FPS}fps)"
        echo "   4) HQ       (~${b3} Mbps típicos em ${CFG_RESOLUTION} @ ${CFG_FPS}fps)"
        echo "   0) Voltar ao menu principal"

        prompt_number "Escolha o perfil Apple ProRes [1-4, 0=voltar]: " 1 4 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2

        CFG_QUALITY_MODE="prores"
        case "$REPLY_NUM" in
            1) CFG_PRORES_PROFILE="0"; CFG_QUALITY_DESC="ProRes Proxy (~${b0} Mbps)" ;;
            2) CFG_PRORES_PROFILE="1"; CFG_QUALITY_DESC="ProRes LT (~${b1} Mbps)" ;;
            3) CFG_PRORES_PROFILE="2"; CFG_QUALITY_DESC="ProRes Standard (~${b2} Mbps)" ;;
            4) CFG_PRORES_PROFILE="3"; CFG_QUALITY_DESC="ProRes HQ (~${b3} Mbps)" ;;
        esac
        return 0
    fi

    local is_crf=0
    case "$CFG_VCODEC_ID" in
        h264|h265|av1|vp9|vp8) is_crf=1 ;;
    esac

    if (( is_crf == 1 )); then
        echo "   1) Qualidade Constante (CRF com teto de bitrate calculado)"
    else
        echo "   1) Qualidade Constante (-q:v com bitrate estimado)"
    fi
    echo "   2) Bitrate Fixo / Alvo (Mbps)"
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha o modo de controle [1-2, 0=voltar]: " 1 2 1 || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    if [[ "$REPLY_NUM" == "1" ]]; then
        local v_high v_med v_low param_label val_min val_max
        case "$CFG_VCODEC_ID" in
            h264)   param_label="CRF";  v_high=18; v_med=22; v_low=27; val_min=0;  val_max=51 ;;
            h265)   param_label="CRF";  v_high=20; v_med=24; v_low=29; val_min=0;  val_max=51 ;;
            av1)    param_label="CRF";  v_high=26; v_med=32; v_low=38; val_min=1;  val_max=63 ;;
            vp9)    param_label="CRF";  v_high=24; v_med=30; v_low=36; val_min=0;  val_max=63 ;;
            vp8)    param_label="CRF";  v_high=18; v_med=26; v_low=34; val_min=4;  val_max=63 ;;
            mpeg2)  param_label="-q:v"; v_high=2;  v_med=4;  v_low=8;  val_min=1;  val_max=31 ;;
            mpeg4)  param_label="-q:v"; v_high=2;  v_med=5;  v_low=9;  val_min=1;  val_max=31 ;;
            mjpeg)  param_label="-q:v"; v_high=2;  v_med=5;  v_low=10; val_min=1;  val_max=31 ;;
            theora) param_label="-q:v"; v_high=8;  v_med=6;  v_low=4;  val_min=0;  val_max=10 ;;
        esac

        local info_h info_m info_l
        info_h="$(calc_crf_bitrate_info "$CFG_VCODEC_ID" "high" "$CFG_RESOLUTION" "$CFG_FPS")"
        info_m="$(calc_crf_bitrate_info "$CFG_VCODEC_ID" "med"  "$CFG_RESOLUTION" "$CFG_FPS")"
        info_l="$(calc_crf_bitrate_info "$CFG_VCODEC_ID" "low"  "$CFG_RESOLUTION" "$CFG_FPS")"

        local hk hmin hmax hcap mk mmin mmax mcap lk lmin lmax lcap
        IFS='|' read -r hk hmin hmax hcap <<< "$info_h"
        IFS='|' read -r mk mmin mmax mcap <<< "$info_m"
        IFS='|' read -r lk lmin lmax lcap <<< "$info_l"

        echo ""
        echo "  Níveis para ${CFG_VCODEC_NAME} em ${CFG_RESOLUTION} @ ${CFG_FPS}fps:"
        printf "   1) Alta      (%s %2d) — estimado ~%s–%s Mbps (teto adotado: %s Mbps)\n" "$param_label" "$v_high" "$hmin" "$hmax" "$hcap"
        printf "   2) Média     (%s %2d) — estimado ~%s–%s Mbps (teto adotado: %s Mbps)\n" "$param_label" "$v_med"  "$mmin" "$mmax" "$mcap"
        printf "   3) Econômica (%s %2d) — estimado ~%s–%s Mbps (teto adotado: %s Mbps)\n" "$param_label" "$v_low"  "$lmin" "$lmax" "$lcap"
        printf "   4) Valor personalizado (%s entre %d e %d)\n" "$param_label" "$val_min" "$val_max"
        echo "   0) Voltar ao menu principal"

        prompt_number "Escolha o nível de qualidade [1-4, 0=voltar]: " 1 4 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2

        local chosen_val chosen_cap_k chosen_min chosen_max chosen_cap_m
        case "$REPLY_NUM" in
            1) chosen_val="$v_high"; chosen_cap_k="$hk"; chosen_min="$hmin"; chosen_max="$hmax"; chosen_cap_m="$hcap" ;;
            2) chosen_val="$v_med";  chosen_cap_k="$mk"; chosen_min="$mmin"; chosen_max="$mmax"; chosen_cap_m="$mcap" ;;
            3) chosen_val="$v_low";  chosen_cap_k="$lk"; chosen_min="$lmin"; chosen_max="$lmax"; chosen_cap_m="$lcap" ;;
            4)
                prompt_number "Informe o valor de ${param_label} [${val_min}-${val_max}]: " "$val_min" "$val_max" 0 || return 2
                chosen_val="$REPLY_NUM"
                local info_c
                info_c="$(calc_crf_bitrate_info "$CFG_VCODEC_ID" "custom" "$CFG_RESOLUTION" "$CFG_FPS" "$chosen_val")"
                IFS='|' read -r chosen_cap_k chosen_min chosen_max chosen_cap_m <<< "$info_c"
                print_info "Bitrate estimado: ~${chosen_min}–${chosen_max} Mbps (teto adotado: ${chosen_cap_m} Mbps)."
                ;;
        esac

        if (( is_crf == 1 )); then
            CFG_QUALITY_MODE="crf"
            CFG_CRF="$chosen_val"
            case "$CFG_VCODEC_ID" in
                h264|h265)
                    CFG_VMAXRATE="${chosen_cap_k}k"
                    CFG_VBUFSIZE="$(( chosen_cap_k * 2 ))k"
                    CFG_QUALITY_DESC="CRF ${chosen_val} (teto ${chosen_cap_m} Mbps, ~${chosen_min}–${chosen_max} Mbps)"
                    ;;
                av1)
                    CFG_SVT_MBR="${chosen_cap_k}"
                    CFG_QUALITY_DESC="CRF ${chosen_val} (teto mbr=${chosen_cap_m} Mbps, ~${chosen_min}–${chosen_max} Mbps)"
                    ;;
                vp9|vp8)
                    CFG_VMAXRATE="${chosen_cap_k}k"
                    CFG_QUALITY_DESC="CRF ${chosen_val} Constrained Quality (teto ${chosen_cap_m} Mbps, ~${chosen_min}–${chosen_max} Mbps)"
                    ;;
            esac
        else
            CFG_QUALITY_MODE="qv"
            CFG_QV="$chosen_val"
            if [[ "$CFG_VCODEC_ID" == "mpeg2" ]]; then
                CFG_VMAXRATE="${chosen_cap_k}k"
                local buf_k=$(( chosen_cap_k / 2 ))
                (( buf_k < 2000 )) && buf_k=2000
                CFG_VBUFSIZE="${buf_k}k"
                CFG_QUALITY_DESC="-q:v ${chosen_val} (teto ${chosen_cap_m} Mbps, ~${chosen_min}–${chosen_max} Mbps)"
            else
                CFG_QUALITY_DESC="-q:v ${chosen_val} (estimado ~${chosen_min}–${chosen_max} Mbps)"
            fi
        fi
    else
        local -a bitrates=("2M" "4M" "6M" "8M" "12M" "16M" "25M")
        echo ""
        local idx=0 br
        for br in "${bitrates[@]}"; do
            (( idx++ ))
            printf "   %d) %s\n" "$idx" "$br"
        done
        echo "   8) Valor personalizado (ex.: 10M, 3500k)"
        echo "   0) Voltar ao menu principal"

        prompt_number "Escolha o bitrate do vídeo [1-8, 0=voltar]: " 1 8 1 || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2

        local chosen_br=""
        if (( REPLY_NUM <= 7 )); then
            chosen_br="${bitrates[$((REPLY_NUM - 1))]}"
        else
            while true; do
                printf "%s" "${C_BOLD}Informe o bitrate (ex.: 5M, 12M, 4500k; 0=voltar): ${C_RESET}"
                if ! IFS= read -r chosen_br; then
                    return 2
                fi
                chosen_br="${chosen_br//[[:space:]]/}"
                chosen_br="${chosen_br/,/.}"
                [[ "$chosen_br" == "0" ]] && return 2
                if [[ "$chosen_br" =~ ^[0-9]+(\.[0-9]+)?[kKmM]$ ]] && (( $(bitrate_to_kbps "$chosen_br") > 0 )); then
                    # FFmpeg interpreta 'm' minúsculo como mili-bits (0.001 bps)! Normaliza para 'M' / 'k'.
                    local unit="${chosen_br: -1}"
                    local num_part="${chosen_br:0:${#chosen_br}-1}"
                    if [[ "$unit" == "m" || "$unit" == "M" ]]; then
                        chosen_br="${num_part}M"
                    else
                        chosen_br="${num_part}k"
                    fi
                    break
                fi
                print_error "Formato inválido '${chosen_br}'. Use números maiores que zero seguidos de 'k' ou 'M' (ex.: 8M, 3.5M ou 4500k)."
            done
        fi

        CFG_QUALITY_MODE="bitrate"
        CFG_VBITRATE="$chosen_br"
        if [[ "$CFG_VCODEC_ID" == "mpeg2" ]]; then
            local br_k max_k buf_k
            br_k="$(bitrate_to_kbps "$chosen_br")"
            max_k=$(( (br_k * 125) / 100 ))
            buf_k=$(( br_k / 2 ))
            (( buf_k < 2000 )) && buf_k=2000
            CFG_VMAXRATE="${max_k}k"
            CFG_VBUFSIZE="${buf_k}k"
            CFG_QUALITY_DESC="Bitrate alvo ${chosen_br} (maxrate ${CFG_VMAXRATE}, bufsize ${CFG_VBUFSIZE})"
        else
            CFG_QUALITY_DESC="Bitrate alvo ${chosen_br}"
        fi
    fi

    return 0
}

custom_step_audio_params() {
    if [[ "$CFG_ACODEC_ID" == "none" ]]; then
        return 0
    fi

    print_section "Personalizado [8/${CUSTOM_TOTAL_STEPS}] — Parâmetros de Áudio (${CFG_ACODEC_NAME})"

    case "$CFG_ACODEC_ID" in
        flac|alac|pcm16|pcm24)
            CFG_ABITRATE=""
            print_info "${CFG_ACODEC_NAME} é sem perdas: seleção de taxa de bits pulada."
            ;;
        ac3|eac3)
            local -a abrs=("192k" "256k" "384k" "448k")
            echo "  Taxa de bits do áudio:"
            echo "   1) 192k"
            echo "   2) 256k"
            echo "   3) 384k"
            echo "   4) 448k"
            echo "   5) Personalizado (ex.: 320k)"
            echo "   0) Voltar ao menu principal"
            prompt_number "Escolha [1-5, 0=voltar]: " 1 5 1 || return 2
            [[ "$REPLY_NUM" == "0" ]] && return 2
            if (( REPLY_NUM <= 4 )); then
                CFG_ABITRATE="${abrs[$((REPLY_NUM - 1))]}"
            else
                while true; do
                    printf "%s" "${C_BOLD}Informe o bitrate de áudio (ex.: 320k; 0=voltar): ${C_RESET}"
                    if ! IFS= read -r CFG_ABITRATE; then return 2; fi
                    CFG_ABITRATE="${CFG_ABITRATE//[[:space:]]/}"
                    [[ "$CFG_ABITRATE" == "0" ]] && return 2
                    if [[ "$CFG_ABITRATE" =~ ^[0-9]+[kK]$ ]] && (( $(bitrate_to_kbps "$CFG_ABITRATE") > 0 )); then
                        CFG_ABITRATE="${CFG_ABITRATE%?}k"
                        break
                    fi
                    print_error "Formato inválido. Use um valor maior que zero em kbps, ex.: 192k ou 320k."
                done
            fi
            ;;
        *)
            local -a abrs=("128k" "192k" "256k" "320k")
            echo "  Taxa de bits do áudio:"
            echo "   1) 128k"
            echo "   2) 192k"
            echo "   3) 256k"
            echo "   4) 320k"
            echo "   5) Personalizado (ex.: 160k)"
            echo "   0) Voltar ao menu principal"
            prompt_number "Escolha [1-5, 0=voltar]: " 1 5 1 || return 2
            [[ "$REPLY_NUM" == "0" ]] && return 2
            if (( REPLY_NUM <= 4 )); then
                CFG_ABITRATE="${abrs[$((REPLY_NUM - 1))]}"
            else
                while true; do
                    printf "%s" "${C_BOLD}Informe o bitrate de áudio (ex.: 160k; 0=voltar): ${C_RESET}"
                    if ! IFS= read -r CFG_ABITRATE; then return 2; fi
                    CFG_ABITRATE="${CFG_ABITRATE//[[:space:]]/}"
                    [[ "$CFG_ABITRATE" == "0" ]] && return 2
                    if [[ "$CFG_ABITRATE" =~ ^[0-9]+[kK]$ ]] && (( $(bitrate_to_kbps "$CFG_ABITRATE") > 0 )); then
                        CFG_ABITRATE="${CFG_ABITRATE%?}k"
                        break
                    fi
                    print_error "Formato inválido. Use um valor maior que zero em kbps, ex.: 160k ou 256k."
                done
            fi
            ;;
    esac

    local def_sr="${TARGET_AUDIO_SAMPLE_RATE:-48000}"
    local def_bits="${TARGET_AUDIO_BITS:-16}"
    local def_ch="${TARGET_AUDIO_CHANNELS:-2}"
    [[ "$CFG_ACODEC_ID" == "opus" ]] && def_sr="48000"
    local def_ch_txt="${def_ch}ch"
    [[ "$def_ch" == "2" ]] && def_ch_txt="Estéreo 2ch"
    [[ "$def_ch" == "1" ]] && def_ch_txt="Mono 1ch"

    echo ""
    echo "  Amostragem e canais (padrão da placa: ${def_sr} Hz, ${def_bits}-bit entrada, ${def_ch_txt}):"
    echo "   1) Manter padrão (${def_sr} Hz / ${def_ch_txt}) [Enter]"
    echo "   2) Personalizar amostragem / canais"
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha [Enter=1, 1-2, 0=voltar]: " 1 2 1 "1" || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2

    if [[ "$REPLY_NUM" == "1" ]]; then
        CFG_ASAMPLE_RATE="$def_sr"
        CFG_ACHANNELS="$def_ch"
    else
        if [[ "$CFG_ACODEC_ID" == "opus" ]]; then
            CFG_ASAMPLE_RATE="48000"
            print_info "Opus exige amostragem de 48000 Hz (mantido automaticamente)."
        else
            local -a sr_opts=()
            local r_cand existing dup
            for r_cand in "${TARGET_AUDIO_SAMPLE_RATE:-48000}" 48000 44100; do
                dup=0
                for existing in "${sr_opts[@]}"; do
                    [[ "$existing" == "$r_cand" ]] && { dup=1; break; }
                done
                (( dup == 0 )) && sr_opts+=("$r_cand")
            done
            echo "  Taxa de amostragem:"
            local sr_idx=0 sr_val
            for sr_val in "${sr_opts[@]}"; do
                (( sr_idx++ ))
                if [[ "$sr_val" == "${TARGET_AUDIO_SAMPLE_RATE:-48000}" ]]; then
                    printf "   %d) %s Hz (padrão nativo da placa)\n" "$sr_idx" "$sr_val"
                else
                    printf "   %d) %s Hz\n" "$sr_idx" "$sr_val"
                fi
            done
            echo "   0) Voltar ao menu principal"
            prompt_number "Escolha [1-${sr_idx}, 0=voltar]: " 1 "$sr_idx" 1 "1" || return 2
            [[ "$REPLY_NUM" == "0" ]] && return 2
            CFG_ASAMPLE_RATE="${sr_opts[$((REPLY_NUM - 1))]}"
        fi

        echo "  Canais de áudio:"
        echo "   1) Estéreo (2 canais)"
        echo "   2) Mono (1 canal)"
        echo "   0) Voltar ao menu principal"
        local ch_def="1"
        [[ "$def_ch" == "1" ]] && ch_def="2"
        prompt_number "Escolha [1-2, 0=voltar]: " 1 2 1 "$ch_def" || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        [[ "$REPLY_NUM" == "1" ]] && CFG_ACHANNELS="2" || CFG_ACHANNELS="1"
    fi

    return 0
}

custom_step_extras() {
    print_section "Personalizado [9/${CUSTOM_TOTAL_STEPS}] — Opções Extras (GPU, Filtros, Áudio, Recorte, Proporção)"

    echo "   1) Manter opções atuais / padrão [Enter]"
    echo "   2) Configurar GPU / desentrelaçamento / ganho / offset / recorte / proporção"
    echo "   0) Voltar ao menu principal"

    prompt_number "Escolha [Enter=1, 1-2, 0=voltar]: " 1 2 1 "1" || return 2
    [[ "$REPLY_NUM" == "0" ]] && return 2
    [[ "$REPLY_NUM" == "1" ]] && return 0

    # 1. Aceleração por GPU
    if (( CFG_VIDEO_COPY == 0 && CLI_HW_EXPLICIT == 0 )) && codec_supports_hw "$CFG_VCODEC_ID"; then
        echo ""
        echo "  Aceleração de codificação:"
        echo "   1) CPU (Software — máxima compatibilidade) [Enter]"
        echo "   2) GPU Automática (NVENC / VA-API / QSV com fallback para CPU)"
        echo "   0) Voltar ao menu principal"
        local hw_def="1"
        [[ "$CFG_HW_MODE" != "cpu" ]] && hw_def="2"
        prompt_number "Escolha [Enter=${hw_def}, 1-2, 0=voltar]: " 1 2 1 "$hw_def" || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        [[ "$REPLY_NUM" == "2" ]] && CFG_HW_MODE="auto" || CFG_HW_MODE="cpu"
    fi

    # 2. Desentrelaçamento
    if (( CFG_VIDEO_COPY == 0 )); then
        echo ""
        echo "  Desentrelaçamento (bwdif — recomendado para VHS / 480i / 576i / 1080i):"
        echo "   1) Desativado"
        echo "   2) Ativado (bwdif)"
        echo "   0) Voltar ao menu principal"
        local deint_def="1"
        (( CFG_DEINTERLACE == 1 )) && deint_def="2"
        prompt_number "Escolha [Enter=${deint_def}, 1-2, 0=voltar]: " 1 2 1 "$deint_def" || return 2
        [[ "$REPLY_NUM" == "0" ]] && return 2
        [[ "$REPLY_NUM" == "2" ]] && CFG_DEINTERLACE=1 || CFG_DEINTERLACE=0
    fi

    # 3. Offset de sincronia de áudio
    if (( AUDIO_AVAILABLE == 1 )) && [[ "$CFG_ACODEC_ID" != "none" ]]; then
        local off_cur="${CFG_AUDIO_OFFSET_RAW:-nenhum}"
        echo ""
        echo "  Ajuste de sincronia de áudio (-itsoffset, ex.: +150ms, -100ms; atual: ${off_cur}):"
        local off_in="" off_sec=""
        while true; do
            printf "%s" "${C_BOLD}Offset de áudio [Enter=manter (${off_cur}), 0=voltar]: ${C_RESET}"
            if ! IFS= read -r off_in; then return 2; fi
            off_in="${off_in//[[:space:]]/}"
            if [[ -z "$off_in" ]]; then
                break
            fi
            [[ "$off_in" == "0" ]] && return 2
            if off_sec="$(parse_offset_to_seconds "$off_in")"; then
                CFG_AUDIO_OFFSET_SEC="$off_sec"
                CFG_AUDIO_OFFSET_RAW="$off_in"
                break
            fi
            print_error "Formato inválido '${off_in}'. Exemplos: +150ms, -100ms, 0.25s."
        done

        # 4. Ganho de volume de áudio
        local gain_cur="${CFG_AUDIO_GAIN_RAW:-nenhum}"
        echo ""
        echo "  Ganho de volume de áudio (ex.: +6dB, -3dB, 150%; atual: ${gain_cur}):"
        local gain_in="" gain_parsed=""
        while true; do
            printf "%s" "${C_BOLD}Ganho de áudio [Enter=manter (${gain_cur}), 0=voltar]: ${C_RESET}"
            if ! IFS= read -r gain_in; then return 2; fi
            gain_in="${gain_in//[[:space:]]/}"
            if [[ -z "$gain_in" ]]; then
                break
            fi
            [[ "$gain_in" == "0" ]] && return 2
            if gain_parsed="$(parse_audio_gain "$gain_in")"; then
                CFG_AUDIO_GAIN="${gain_parsed%%|*}"
                CFG_AUDIO_GAIN_BOOST="${gain_parsed#*|}"
                CFG_AUDIO_GAIN_RAW="$gain_in"
                break
            fi
            print_error "Ganho inválido '${gain_in}'. Exemplos: +6dB, -3dB, 1.5, 150%."
        done
    fi

    # 5. Recorte de bordas (crop) — apenas fora de -c:v copy
    if (( CFG_VIDEO_COPY == 0 )); then
        local crop_cur="${CFG_CROP:-nenhum}"
        echo ""
        echo "  Recorte de bordas / overscan (ex.: 1440:1080 ou 704:464:8:8; atual: ${crop_cur}):"
        local crop_in="" crop_norm=""
        while true; do
            printf "%s" "${C_BOLD}Recorte (crop) [Enter=manter (${crop_cur}), 0=voltar]: ${C_RESET}"
            if ! IFS= read -r crop_in; then return 2; fi
            crop_in="${crop_in//[[:space:]]/}"
            if [[ -z "$crop_in" ]]; then
                break
            fi
            [[ "$crop_in" == "0" ]] && return 2
            if crop_norm="$(parse_crop_spec "$crop_in")"; then
                CFG_CROP="$crop_norm"
                break
            fi
            print_error "Recorte inválido '${crop_in}'. Exemplos: 1440:1080, 704:464:8:8 ou 1440x1080+240+0."
        done
    fi

    # 6. Proporção de exibição (aspect ratio / DAR)
    local asp_cur="${CFG_ASPECT:-automático}"
    echo ""
    echo "  Correção de proporção de tela / DAR (ex.: 4:3, 16:9; atual: ${asp_cur}):"
    local asp_in="" asp_norm=""
    while true; do
        printf "%s" "${C_BOLD}Proporção (aspect) [Enter=manter (${asp_cur}), 0=voltar]: ${C_RESET}"
        if ! IFS= read -r asp_in; then return 2; fi
        asp_in="${asp_in//[[:space:]]/}"
        if [[ -z "$asp_in" ]]; then
            break
        fi
        [[ "$asp_in" == "0" ]] && return 2
        if asp_norm="$(parse_aspect_spec "$asp_in")"; then
            CFG_ASPECT="$asp_norm"
            break
        fi
        print_error "Proporção inválida '${asp_in}'. Exemplos: 4:3, 16:9, 16:10 ou 1.333."
    done

    return 0
}

custom_step_filename() {
    print_section "Personalizado [10/${CUSTOM_TOTAL_STEPS}] — Nome do Arquivo de Saída"

    local auto_preview="captura_$(date +%Y-%m-%d_%H-%M-%S).${CFG_CONTAINER}"
    echo "  Pasta de destino: ${OUTPUT_DIR}"
    echo "  Padrão automático: ${auto_preview}"
    echo "  (Pressione Enter para aceitar o padrão ou digite um nome; 0 para voltar)"

    local input=""
    printf "%s" "${C_BOLD}Nome do arquivo: ${C_RESET}"
    if ! IFS= read -r input; then
        return 2
    fi
    input="${input#"${input%%[![:space:]]*}"}"
    input="${input%"${input##*[![:space:]]}"}"

    [[ "$input" == "0" ]] && return 2

    generate_unique_filename "$input" "$CFG_CONTAINER"
    return 0
}

run_custom_mode() {
    reset_cfg
    CFG_LABEL="Personalizado"
    if (( CLI_OUTPUT_SPECIFIED == 1 )); then
        CUSTOM_TOTAL_STEPS=9
    else
        CUSTOM_TOTAL_STEPS=10
    fi

    custom_step_video_codec   || return 2
    custom_step_container     || return 2
    custom_step_audio_codec   || return 2
    custom_step_input_format  || return 2
    custom_step_resolution    || return 2
    custom_step_fps           || return 2
    custom_step_video_quality || return 2
    custom_step_audio_params  || return 2
    custom_step_extras        || return 2
    if (( CLI_OUTPUT_SPECIFIED == 0 )); then
        custom_step_filename  || return 2
    fi

    if (( CLI_DRY_RUN == 0 )); then
        save_last_custom_config
    fi
    if [[ -n "$CLI_SAVE_PRESET" ]]; then
        save_named_preset "$CLI_SAVE_PRESET" || true
    fi

    execute_recording
}

# ------------------------------------------------------------------------------
# Menu Principal
# ------------------------------------------------------------------------------
show_main_menu() {
    local free_bytes free_human
    free_bytes="$(get_disk_free_bytes "$OUTPUT_DIR")"
    free_human="$(format_bytes_human "${free_bytes:-0}")"

    local preview_badge="${C_DIM}DESATIVADO${C_RESET}"
    (( CLI_PREVIEW_WHILE_REC == 1 )) && preview_badge="${C_GREEN}${C_BOLD}ATIVADO${C_RESET}"

    print_banner
    echo "  ${C_DIM}Vídeo:${C_RESET} ${C_GREEN}${VIDEO_DEV}${C_RESET}   ${C_DIM}Áudio:${C_RESET} ${AUDIO_DESC}"
    if (( CLI_OUTPUT_SPECIFIED == 1 )); then
        echo "  ${C_DIM}Saída:${C_RESET} ${C_GREEN}${OUTPUT_DIR}/${CLI_OUTPUT_NAME}${C_RESET} ${C_DIM}(+ extensão)   Disco livre: ${free_human}${C_RESET}"
    else
        echo "  ${C_DIM}Pasta:${C_RESET} ${OUTPUT_DIR}   ${C_DIM}Disco livre:${C_RESET} ${free_human}"
    fi

    local -a active_flags=()
    [[ "$ACTIVE_PROFILE_NAME" != "default" ]] && active_flags+=("Perfil:${ACTIVE_PROFILE_NAME}")
    (( CLI_PREVIEW_WHILE_REC == 1 )) && active_flags+=("Preview simultâneo")
    [[ "$CLI_HW_MODE" != "cpu" ]] && active_flags+=("GPU:${CLI_HW_MODE}")
    [[ -n "$CLI_DELAY_SEC" ]] && active_flags+=("Delay:${CLI_DELAY_RAW}")
    [[ -n "$CLI_DURATION_SEC" ]] && active_flags+=("Timer:${CLI_DURATION_RAW}")
    [[ -n "$CLI_SPLIT_SEC" ]] && active_flags+=("Split:${CLI_SPLIT_RAW}")
    (( CLI_DEINTERLACE == 1 )) && active_flags+=("Desentrelaçar")
    [[ -n "$CLI_CROP" ]] && active_flags+=("Crop:${CLI_CROP}")
    [[ -n "$CLI_ASPECT" ]] && active_flags+=("Aspect:${CLI_ASPECT}")
    [[ -n "$CLI_AUDIO_GAIN" ]] && active_flags+=("Ganho:${CLI_AUDIO_GAIN_RAW}")
    [[ -n "$CLI_AUDIO_OFFSET_SEC" ]] && active_flags+=("Offset:${CLI_AUDIO_OFFSET_RAW}")
    [[ -n "$CLI_SAVE_PRESET" ]] && active_flags+=("SalvarPreset:${CLI_SAVE_PRESET}")
    (( CLI_DRY_RUN == 1 )) && active_flags+=("DRY-RUN")
    if (( ${#active_flags[@]} > 0 )); then
        echo "  ${C_DIM}Flags:${C_RESET} ${C_CYAN}${active_flags[*]}${C_RESET}"
    fi

    local fhd_res="${TARGET_PRESET_FHD_RES:-1920x1080}"
    local hd_res="${TARGET_PRESET_HD_RES:-1280x720}"
    local p_fps="${TARGET_PRESET_FPS:-30}"
    local prev_res="${TARGET_PREVIEW_RES:-$fhd_res}"
    local prev_fps="${TARGET_PREVIEW_FPS:-$p_fps}"
    local sr_khz
    sr_khz="$(LC_NUMERIC=C awk -v r="${TARGET_AUDIO_SAMPLE_RATE:-48000}" 'BEGIN { v=r/1000.0; if (v == int(v)) printf "%dkHz", v; else printf "%.1fkHz", v }')"
    local ch_word="Estéreo"
    [[ "${TARGET_AUDIO_CHANNELS:-2}" == "1" ]] && ch_word="Mono"
    local p9_codec="MJPEG (copy nativo)"
    if ! target_has_input_fmt "mjpeg"; then
        if target_has_input_fmt "h264"; then
            p9_codec="H.264 (copy nativo)"
        else
            p9_codec="MJPEG (-q:v 3)     "
        fi
    fi

    print_section "Combinações Prontas (Presets — ${p_fps}fps | Áudio ${sr_khz} ${TARGET_AUDIO_BITS:-16}-bit ${ch_word})"
    printf "   1) Full HD Universal       ${C_DIM}%-9s @ %sfps | H.264 (CRF 20, ~8–12M)  + AAC 192k  | .mp4${C_RESET}\n" "$fhd_res" "$p_fps"
    printf "   2) HD Compacto             ${C_DIM}%-9s @ %sfps | H.264 (CRF 22, ~3–5M)   + AAC 128k  | .mp4${C_RESET}\n" "$hd_res" "$p_fps"
    printf "   3) Full HD Seguro          ${C_DIM}%-9s @ %sfps | H.264 (CRF 19, ~9–14M)  + AAC 256k  | .mkv${C_RESET}\n" "$fhd_res" "$p_fps"
    printf "   4) Full HD Alta Eficiência ${C_DIM}%-9s @ %sfps | H.265 (CRF 23, ~5–8M)   + Opus 192k | .mkv${C_RESET}\n" "$fhd_res" "$p_fps"
    printf "   5) HD Alta Eficiência      ${C_DIM}%-9s @ %sfps | H.265 (CRF 24, ~2–3,5M) + AAC 128k  | .mp4${C_RESET}\n" "$hd_res" "$p_fps"
    printf "   6) Full HD Web             ${C_DIM}%-9s @ %sfps | VP9   (CRF 30, ~5–8M)   + Opus 192k | .webm${C_RESET}\n" "$fhd_res" "$p_fps"
    printf "   7) HD Web                  ${C_DIM}%-9s @ %sfps | VP9   (CRF 32, ~2–4M)   + Opus 128k | .webm${C_RESET}\n" "$hd_res" "$p_fps"
    printf "   8) Full HD Clássico        ${C_DIM}%-9s @ %sfps | MPEG-2 (12M)            + MP3 256k  | .mpg${C_RESET}\n" "$fhd_res" "$p_fps"
    printf "   9) Full HD Edição/CPU Leve ${C_DIM}%-9s @ %sfps | %-23s + AAC 256k  | .mkv${C_RESET}\n" "$fhd_res" "$p_fps" "$p9_codec"
    echo ""
    echo "  10) ${C_BOLD}Apenas visualizar ao vivo${C_RESET} ${C_DIM}(Preview ffplay ${prev_res} @ ${prev_fps}fps sem gravar)${C_RESET}"
    echo "  11) ${C_BOLD}Personalizado${C_RESET}             ${C_DIM}(Configuração passo a passo — todos os codecs)${C_RESET}"
    local last_sum saved_count=0
    local -a saved_pfiles=()
    shopt -s nullglob
    saved_pfiles=("${PRESETS_DIR}"/*.conf)
    shopt -u nullglob
    saved_count=${#saved_pfiles[@]}

    if last_sum="$(get_last_custom_summary 2>/dev/null)"; then
        if (( saved_count > 0 )); then
            echo "  12) ${C_BOLD}Presets salvos / última${C_RESET}   ${C_DIM}(${saved_count} salvo(s) + última: ${last_sum})${C_RESET}"
        else
            echo "  12) ${C_BOLD}Presets salvos / última${C_RESET}   ${C_DIM}(${last_sum})${C_RESET}"
        fi
    elif (( saved_count > 0 )); then
        echo "  12) ${C_BOLD}Presets salvos / última${C_RESET}   ${C_DIM}(${saved_count} preset(s) nomeado(s))${C_RESET}"
    else
        echo "  12) ${C_DIM}Presets salvos / última   (nenhuma configuração salva ainda)${C_RESET}"
    fi
    echo "  13) Testar sinal de áudio     ${C_DIM}(captura 2s e mede nível em dB)${C_RESET}"
    echo "  14) Preview durante gravação  [${preview_badge}]"
    echo "  15) Trocar / redetectar placa ${C_DIM}(perfil ativo: ${ACTIVE_PROFILE_NAME})${C_RESET}"
    echo "   0) Sair"
    echo ""
}

show_usage() {
    cat <<EOF
Uso: $(basename "$0") [opções] [caminho_ou_arquivo_de_saida]

Interface interativa em Bash para captura e visualização via placas de captura
USB (V4L2 + PipeWire/ALSA) no Fedora 44.
Perfil de hardware ativo: ${TARGET_CONFIG_FILE}

Opções de hardware e perfis:
      --detect              Detecta a placa de captura USB conectada e cria/atualiza
                            o perfil ativo (também roda automaticamente se ausente).
      --profile <nome>      Seleciona um perfil de placa em ~/.config/gravagil/targets/<nome>.conf
                            (use 'default' para ~/.config/gravagil/target.conf).
      --list-profiles       Lista os perfis de placas de captura salvos e sai.
      --hw [modo]           Aceleração por GPU: auto (padrão), vaapi, nvenc, qsv ou cpu.
                            Faz fallback automático para CPU se a GPU não suportar o codec.

Filtros de vídeo e áudio:
      --deinterlace         Aplica desentrelaçamento bwdif (ideal para VHS / 480i / 1080i).
      --crop <espec>        Recorta bordas/overscan (ex.: 1440:1080, 704:464:8:8, 1440x1080+240+0).
      --aspect <prop>       Define proporção de tela / DAR (ex.: 4:3, 16:9, 16:10, 1.333).
      --audio-gain <val>    Ajusta ganho do áudio (ex.: +6dB, -3dB, 1.5, 150%; aplica limiter > 0dB).
      --audio-offset <val>  Ajusta sincronia do áudio (ex.: +150ms, -100ms, 0.2s).

Opções de saída, presets e execução:
  -o, --output <caminho>    Define o caminho e/ou nome do arquivo de saída
                            (pula a pergunta de nome no modo personalizado).
  -P, --preset <1-9>        Inicia diretamente o preset N sem abrir o menu.
      --last                Repete imediatamente a última configuração personalizada.
      --use-preset <nome>   Carrega e executa um preset personalizado salvo.
      --save-preset <nome>  Salva a configuração personalizada atual com o nome informado.
      --list-presets        Lista os presets personalizados salvos e sai.
  -p, --preview             Exibe preview ao vivo (ffplay) simultaneamente à gravação.
      --delay <tempo>       Contagem regressiva antes de iniciar (ex.: 5s, 10s, 1m).
  -t, --duration <tempo>    Encerra automaticamente após o tempo (ex.: 30s, 45m, 1h30m, 01:30:00).
      --split <tempo>       Divide a gravação em segmentos (ex.: 30m, 1h, 00:30:00).
      --dry-run             Mostra resumo, estimativa de disco e comando FFmpeg sem gravar.

Diagnóstico:
      --check               Verifica dependências, perfil target.conf, hardware e áudio.
      --audio-test          Executa apenas o teste de nível de áudio (2s) e sai.
  -h, --help                Exibe esta ajuda.

Exemplos:
  $(basename "$0") --detect                                    # Detecta placa padrão (target.conf)
  $(basename "$0") --detect --profile vhs                      # Salva perfil separado 'vhs'
  $(basename "$0") --profile vhs --deinterlace --aspect 4:3    # Captura VHS 4:3 desentrelaçado
  $(basename "$0") -P 1 --delay 5s -t 30m ~/Videos/aula.mp4    # Preset 1, delay 5s, 30 min
  $(basename "$0") --use-preset vhs --audio-gain +6dB          # Usa preset salvo com ganho +6dB
  $(basename "$0") --preset 4 --hw auto --dry-run              # Simula comando H.265 sem gravar
EOF
}

main() {
    local check_only=0
    local cli_output_raw=""
    local end_of_opts=0

    while (( $# > 0 )); do
        if (( end_of_opts == 0 )); then
            case "$1" in
                -h|--help)
                    show_usage
                    exit 0
                    ;;
                --check)
                    check_only=1
                    shift
                    continue
                    ;;
                --detect)
                    CLI_DETECT=1
                    shift
                    continue
                    ;;
                --profile)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--profile' exige um nome de perfil (ex.: vhs, hdmi, default)."
                        exit 1
                    fi
                    CLI_PROFILE="$2"
                    shift 2
                    continue
                    ;;
                --profile=*)
                    CLI_PROFILE="${1#--profile=}"
                    [[ -n "$CLI_PROFILE" ]] || { print_error "A opção '--profile=' exige um valor."; exit 1; }
                    shift
                    continue
                    ;;
                --list-profiles)
                    CLI_LIST_PROFILES=1
                    shift
                    continue
                    ;;
                --save-preset)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--save-preset' exige um nome (ex.: vhs, aula)."
                        exit 1
                    fi
                    if ! validate_safe_name "$2"; then
                        print_error "Nome de preset inválido '${2}'. Use letras, números, '.', '_' ou '-'."
                        exit 1
                    fi
                    CLI_SAVE_PRESET="$2"
                    shift 2
                    continue
                    ;;
                --save-preset=*)
                    CLI_SAVE_PRESET="${1#--save-preset=}"
                    if ! validate_safe_name "$CLI_SAVE_PRESET"; then
                        print_error "Nome de preset inválido '${CLI_SAVE_PRESET}'. Use letras, números, '.', '_' ou '-'."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --use-preset|--saved-preset)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '$1' exige o nome de um preset salvo."
                        exit 1
                    fi
                    if ! validate_safe_name "$2"; then
                        print_error "Nome de preset inválido '${2}'."
                        exit 1
                    fi
                    CLI_USE_PRESET="$2"
                    shift 2
                    continue
                    ;;
                --use-preset=*|--saved-preset=*)
                    CLI_USE_PRESET="${1#*=}"
                    if ! validate_safe_name "$CLI_USE_PRESET"; then
                        print_error "Nome de preset inválido '${CLI_USE_PRESET}'."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --list-presets)
                    CLI_LIST_PRESETS=1
                    shift
                    continue
                    ;;
                --delay)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--delay' exige um tempo (ex.: 5s, 10, 1m)."
                        exit 1
                    fi
                    CLI_DELAY_RAW="$2"
                    if ! CLI_DELAY_SEC="$(parse_duration_to_seconds "$2")"; then
                        print_error "Atraso inválido '${2}'. Exemplos: 5s, 10s, 1m."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --delay=*)
                    CLI_DELAY_RAW="${1#--delay=}"
                    if ! CLI_DELAY_SEC="$(parse_duration_to_seconds "$CLI_DELAY_RAW")"; then
                        print_error "Atraso inválido '${CLI_DELAY_RAW}'. Exemplos: 5s, 10s, 1m."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --audio-gain)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--audio-gain' exige um valor (ex.: +6dB, -3dB, 1.5, 150%)."
                        exit 1
                    fi
                    local g_parsed
                    if ! g_parsed="$(parse_audio_gain "$2")"; then
                        print_error "Ganho de áudio inválido '${2}'. Exemplos: +6dB, -3dB, 1.5, 150%."
                        exit 1
                    fi
                    CLI_AUDIO_GAIN="${g_parsed%%|*}"
                    CLI_AUDIO_GAIN_BOOST="${g_parsed#*|}"
                    CLI_AUDIO_GAIN_RAW="$2"
                    shift 2
                    continue
                    ;;
                --audio-gain=*)
                    local g_raw="${1#--audio-gain=}" g_parsed
                    if ! g_parsed="$(parse_audio_gain "$g_raw")"; then
                        print_error "Ganho de áudio inválido '${g_raw}'. Exemplos: +6dB, -3dB, 1.5, 150%."
                        exit 1
                    fi
                    CLI_AUDIO_GAIN="${g_parsed%%|*}"
                    CLI_AUDIO_GAIN_BOOST="${g_parsed#*|}"
                    CLI_AUDIO_GAIN_RAW="$g_raw"
                    shift
                    continue
                    ;;
                --crop)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--crop' exige dimensões (ex.: 1440:1080 ou 704:464:8:8)."
                        exit 1
                    fi
                    if ! CLI_CROP="$(parse_crop_spec "$2")"; then
                        print_error "Recorte inválido '${2}'. Exemplos: 1440:1080, 704:464:8:8 ou 1440x1080+240+0."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --crop=*)
                    local c_raw="${1#--crop=}"
                    if ! CLI_CROP="$(parse_crop_spec "$c_raw")"; then
                        print_error "Recorte inválido '${c_raw}'. Exemplos: 1440:1080, 704:464:8:8 ou 1440x1080+240+0."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --aspect)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--aspect' exige uma proporção (ex.: 4:3, 16:9, 1.333)."
                        exit 1
                    fi
                    if ! CLI_ASPECT="$(parse_aspect_spec "$2")"; then
                        print_error "Proporção inválida '${2}'. Exemplos: 4:3, 16:9, 16:10 ou 1.333."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --aspect=*)
                    local a_raw="${1#--aspect=}"
                    if ! CLI_ASPECT="$(parse_aspect_spec "$a_raw")"; then
                        print_error "Proporção inválida '${a_raw}'. Exemplos: 4:3, 16:9, 16:10 ou 1.333."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --audio-test)
                    CLI_AUDIO_TEST=1
                    shift
                    continue
                    ;;
                -p|--preview)
                    CLI_PREVIEW_WHILE_REC=1
                    shift
                    continue
                    ;;
                --last)
                    CLI_USE_LAST=1
                    shift
                    continue
                    ;;
                --dry-run)
                    CLI_DRY_RUN=1
                    shift
                    continue
                    ;;
                --deinterlace)
                    CLI_DEINTERLACE=1
                    shift
                    continue
                    ;;
                -o|--output)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '$1' exige um caminho ou nome de arquivo."
                        exit 1
                    fi
                    if [[ -n "$cli_output_raw" ]]; then
                        print_error "Informe apenas um caminho/arquivo de saída."
                        exit 1
                    fi
                    cli_output_raw="$2"
                    shift 2
                    continue
                    ;;
                --output=*)
                    if [[ -n "$cli_output_raw" ]]; then
                        print_error "Informe apenas um caminho/arquivo de saída."
                        exit 1
                    fi
                    cli_output_raw="${1#--output=}"
                    [[ -n "$cli_output_raw" ]] || { print_error "A opção '--output=' exige um valor."; exit 1; }
                    shift
                    continue
                    ;;
                -P|--preset)
                    if (( $# < 2 )) || [[ ! "$2" =~ ^[1-9]$ ]]; then
                        print_error "A opção '$1' exige um número de preset entre 1 e 9."
                        exit 1
                    fi
                    CLI_PRESET="$2"
                    shift 2
                    continue
                    ;;
                --preset=*)
                    CLI_PRESET="${1#--preset=}"
                    if [[ ! "$CLI_PRESET" =~ ^[1-9]$ ]]; then
                        print_error "Preset inválido '${CLI_PRESET}'. Escolha um número entre 1 e 9."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                -t|--duration)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '$1' exige uma duração (ex.: 30m, 01:30:00)."
                        exit 1
                    fi
                    CLI_DURATION_RAW="$2"
                    if ! CLI_DURATION_SEC="$(parse_duration_to_seconds "$2")"; then
                        print_error "Duração inválida '${2}'. Exemplos: 30s, 45m, 1h30m, 01:30:00."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --duration=*)
                    CLI_DURATION_RAW="${1#--duration=}"
                    if ! CLI_DURATION_SEC="$(parse_duration_to_seconds "$CLI_DURATION_RAW")"; then
                        print_error "Duração inválida '${CLI_DURATION_RAW}'. Exemplos: 30s, 45m, 1h30m, 01:30:00."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --split)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--split' exige uma duração por segmento (ex.: 30m, 1h)."
                        exit 1
                    fi
                    CLI_SPLIT_RAW="$2"
                    if ! CLI_SPLIT_SEC="$(parse_duration_to_seconds "$2")"; then
                        print_error "Tempo de segmento inválido '${2}'. Exemplos: 15m, 30m, 1h, 00:30:00."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --split=*)
                    CLI_SPLIT_RAW="${1#--split=}"
                    if ! CLI_SPLIT_SEC="$(parse_duration_to_seconds "$CLI_SPLIT_RAW")"; then
                        print_error "Tempo de segmento inválido '${CLI_SPLIT_RAW}'. Exemplos: 15m, 30m, 1h, 00:30:00."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --hw)
                    CLI_HW_EXPLICIT=1
                    if (( $# >= 2 )) && [[ "$2" =~ ^(auto|vaapi|nvenc|qsv|cpu)$ ]]; then
                        CLI_HW_MODE="$2"
                        shift 2
                    else
                        CLI_HW_MODE="auto"
                        shift
                    fi
                    continue
                    ;;
                --hw=*)
                    CLI_HW_EXPLICIT=1
                    CLI_HW_MODE="${1#--hw=}"
                    if [[ ! "$CLI_HW_MODE" =~ ^(auto|vaapi|nvenc|qsv|cpu)$ ]]; then
                        print_error "Modo --hw inválido '${CLI_HW_MODE}'. Use: auto, vaapi, nvenc, qsv ou cpu."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --audio-offset)
                    if (( $# < 2 )) || [[ -z "$2" ]]; then
                        print_error "A opção '--audio-offset' exige um valor (ex.: +150ms, -100ms, 0.2s)."
                        exit 1
                    fi
                    CLI_AUDIO_OFFSET_RAW="$2"
                    if ! CLI_AUDIO_OFFSET_SEC="$(parse_offset_to_seconds "$2")"; then
                        print_error "Offset de áudio inválido '${2}'. Exemplos: +150ms, -100ms, 0.25s."
                        exit 1
                    fi
                    shift 2
                    continue
                    ;;
                --audio-offset=*)
                    CLI_AUDIO_OFFSET_RAW="${1#--audio-offset=}"
                    if ! CLI_AUDIO_OFFSET_SEC="$(parse_offset_to_seconds "$CLI_AUDIO_OFFSET_RAW")"; then
                        print_error "Offset de áudio inválido '${CLI_AUDIO_OFFSET_RAW}'. Exemplos: +150ms, -100ms, 0.25s."
                        exit 1
                    fi
                    shift
                    continue
                    ;;
                --)
                    end_of_opts=1
                    shift
                    continue
                    ;;
                -*)
                    print_error "Opção desconhecida: $1"
                    show_usage >&2
                    exit 1
                    ;;
            esac
        fi

        if [[ -n "$cli_output_raw" ]]; then
            print_error "Argumento extra inesperado: '$1' (saída já definida como '${cli_output_raw}')."
            show_usage >&2
            exit 1
        fi
        cli_output_raw="$1"
        shift
    done

    local direct_modes=0
    [[ -n "$CLI_PRESET" ]] && (( direct_modes++ ))
    (( CLI_USE_LAST == 1 )) && (( direct_modes++ ))
    [[ -n "$CLI_USE_PRESET" ]] && (( direct_modes++ ))
    if (( direct_modes > 1 )); then
        print_error "Não é possível combinar '--preset', '--last' e '--use-preset' ao mesmo tempo."
        exit 1
    fi

    if [[ -n "$CLI_PROFILE" ]]; then
        set_active_profile "$CLI_PROFILE" || exit 1
    fi

    if (( CLI_LIST_PROFILES == 1 )); then
        list_hardware_profiles
        exit 0
    fi
    if (( CLI_LIST_PRESETS == 1 )); then
        list_saved_presets
        exit 0
    fi

    if [[ -n "$cli_output_raw" ]]; then
        configure_cli_output "$cli_output_raw"
    fi

    check_dependencies

    if (( CLI_DETECT == 1 )); then
        run_hardware_detection_wizard "explicit"
        exit 0
    fi

    ensure_target_config

    if (( check_only == 1 )); then
        print_ok "Dependências obrigatórias OK (${#AVAILABLE_ENCODERS[@]} encoders disponíveis no ffmpeg)."
        print_ok "Perfil [${ACTIVE_PROFILE_NAME}] carregado: ${TARGET_CONFIG_FILE} — ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID})"
        detect_video_device
        print_ok "Vídeo detectado: ${VIDEO_DEV} (formatos: ${TARGET_INPUT_FORMATS})"
        if detect_audio_device; then
            print_ok "Áudio detectado: ${AUDIO_DESC}"
            test_audio_signal || true
        else
            if [[ "$TARGET_HAS_AUDIO" == "0" ]]; then
                print_info "Placa configurada sem áudio integrado em target.conf."
            else
                print_warn "Áudio da placa não detectado (PipeWire/ALSA)."
            fi
        fi
        local free_b
        free_b="$(get_disk_free_bytes "$OUTPUT_DIR")"
        print_ok "Espaço livre em ${OUTPUT_DIR}: $(format_bytes_human "${free_b:-0}")"
        exit 0
    fi

    if (( CLI_AUDIO_TEST == 1 )); then
        if detect_audio_device; then
            print_ok "Áudio detectado: ${AUDIO_DESC}"
            test_audio_signal
            exit $?
        else
            print_error "Fonte de áudio da placa ${TARGET_NAME} (${TARGET_VID}:${TARGET_PID}) não detectada."
            exit 1
        fi
    fi

    detect_hardware_all

    # Execução direta via --preset, --last ou --use-preset (sem abrir menu)
    if [[ -n "$CLI_PRESET" ]]; then
        run_preset "$CLI_PRESET"
        exit $?
    fi
    if (( CLI_USE_LAST == 1 )); then
        if ! load_last_custom_config; then
            print_error "Nenhuma configuração personalizada salva encontrada em ${LAST_CONFIG_FILE}."
            exit 1
        fi
        if [[ -n "$CLI_SAVE_PRESET" ]]; then
            save_named_preset "$CLI_SAVE_PRESET" || true
        fi
        execute_recording
        exit $?
    fi
    if [[ -n "$CLI_USE_PRESET" ]]; then
        if ! load_named_preset "$CLI_USE_PRESET"; then
            print_error "Preset personalizado '${CLI_USE_PRESET}' não encontrado em ${PRESETS_DIR}/${CLI_USE_PRESET}.conf."
            echo "Liste os presets disponíveis com: $(basename "$0") --list-presets" >&2
            exit 1
        fi
        if [[ -n "$CLI_SAVE_PRESET" ]]; then
            save_named_preset "$CLI_SAVE_PRESET" || true
        fi
        execute_recording
        exit $?
    fi

    while true; do
        show_main_menu
        if ! prompt_number "Escolha uma opção [1-15, 0=sair]: " 1 15 1; then
            echo "Encerrando."
            exit 0
        fi

        case "$REPLY_NUM" in
            0)
                print_info "Encerrado."
                exit 0
                ;;
            1|2|3|4|5|6|7|8|9)
                run_preset "$REPLY_NUM"
                exit $?
                ;;
            10)
                run_live_preview
                exit $?
                ;;
            11)
                run_custom_mode
                local rc=$?
                if (( rc == 2 )); then
                    continue
                fi
                exit "$rc"
                ;;
            12)
                manage_saved_presets_menu
                local prc=$?
                if (( prc == 0 )); then
                    execute_recording
                    exit $?
                fi
                ;;
            13)
                test_audio_signal || true
                ;;
            14)
                if (( CLI_PREVIEW_WHILE_REC == 1 )); then
                    CLI_PREVIEW_WHILE_REC=0
                    print_info "Preview simultâneo durante gravação DESATIVADO."
                else
                    CLI_PREVIEW_WHILE_REC=1
                    print_ok "Preview simultâneo durante gravação ATIVADO."
                fi
                ;;
            15)
                manage_hardware_profiles_menu
                ;;
        esac
    done
}

main "$@"
