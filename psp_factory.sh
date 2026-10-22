#!/bin/bash
set -e

# ─────────────────────────────────────────────
# COLORES
# ─────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GAMES_DIR="$(pwd)/games"
OUTPUT_DIR="$GAMES_DIR/procesados"
LOG_FILE="$OUTPUT_DIR/.log"

# ─────────────────────────────────────────────
# REGISTRO DE CONVERSIONES
# ─────────────────────────────────────────────
log_line() {
  [ -d "$OUTPUT_DIR" ] || return 0
  printf '%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE" 2>/dev/null || true
}

# ─────────────────────────────────────────────
# PERMISOS: el contenedor escribe como root
# ─────────────────────────────────────────────
fix_permissions() {
  [ -d "${GAMES_DIR:-}" ] || return 0
  docker image inspect psp-factory >/dev/null 2>&1 || return 0
  docker run --rm -v "$GAMES_DIR:/app/games" psp-factory \
    chown -R "$(id -u):$(id -g)" /app/games >/dev/null 2>&1 || {
      echo -e "${YELLOW}⚠️  No se pudieron ajustar los permisos de games/.${NC}"
      echo -e "   Si no puedes borrar archivos: sudo chown -R \"$USER:$USER\" \"$GAMES_DIR\""
    }
}

# ─────────────────────────────────────────────
# PSP MONTADA
# ─────────────────────────────────────────────
find_psp_root() {
  local user="${USER:-$(id -un)}" root="${PSP_ROOT:-}" cand
  if [ -n "$root" ]; then
    if [ -d "$root/PSP/GAME" ] || [ -f "$root/MSTK_PRO.IND" ] || [ -f "$root/MEMSTICK.IND" ]; then
      printf '%s\n' "$root"
    fi
    return 0
  fi
  for cand in "/media/$user/disk" "/media/$user"/* "/run/media/$user"/*; do
    if [ -d "$cand/PSP/GAME" ] || [ -f "$cand/MSTK_PRO.IND" ] || [ -f "$cand/MEMSTICK.IND" ]; then
      printf '%s\n' "$cand"
      return
    fi
  done
}

# ─────────────────────────────────────────────
# DETECTAR SALIDAS NUEVAS/REGENERADAS
# ─────────────────────────────────────────────
detect_new_dirs() {
  local before_file="$1" marker="$2" after_file
  after_file=$(mktemp)
  find "$OUTPUT_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort > "$after_file"
  mapfile -t NEW_DIRS < <(comm -13 "$before_file" "$after_file")
  rm -f "$after_file"
  if [ ${#NEW_DIRS[@]} -eq 0 ]; then
    mapfile -t NEW_DIRS < <(find "$OUTPUT_DIR" -maxdepth 2 \
      \( -name EBOOT.PBP -o -name PBOOT.PBP \) -newer "$marker" -printf '%h\0' \
      | xargs -0 -r -n1 basename | sort -u)
  fi
}

# ─────────────────────────────────────────────
# ESPERAR A QUE LA PSP ESTÉ MONTADA
# ─────────────────────────────────────────────
wait_for_psp() {
  local root wait deadline
  root="$(find_psp_root)"
  if [ -n "$root" ]; then
    printf '%s\n' "$root"
    return 0
  fi

  # Sin terminal no bloqueamos (útil para pipes y pruebas).
  [ -t 0 ] || return 1

  wait="${PSP_MOUNT_WAIT:-30}"
  [[ "$wait" =~ ^[0-9]+$ ]] || wait=30
  echo -e "${YELLOW}PSP no detectada.${NC}" >&2
  echo -e "Conéctala en modo USB (△ → Power and USB → USB mode)." >&2
  echo -e "Si ya está conectada, móntala: udisksctl mount -b /dev/sdX1" >&2
  echo -e "Esperando ${wait}s; pulsa Ctrl+C para omitir." >&2
  deadline=$((SECONDS + wait))
  while [ "$SECONDS" -lt "$deadline" ]; do
    sleep 2
    root="$(find_psp_root)"
    if [ -n "$root" ]; then
      printf '%s\n' "$root"
      return 0
    fi
  done
  echo -e "${YELLOW}No se detectó la PSP.${NC}" >&2
  return 1
}

# ─────────────────────────────────────────────
# CARGA EN LA PSP (NOMBRES Y RUTAS POR TIPO)
# ─────────────────────────────────────────────
install_processed() {
  local type="$1" src="$2" thumb="${3:-}" root key dest dir moved resp

  case "$type" in
    gba | ps1)
      [ -d "$src" ] && [ -f "$src/EBOOT.PBP" ] || {
        echo -e "${RED}❌ No es una carpeta de juego válida: $src${NC}" >&2
        return 1
      }
      ;;
    video)
      [ -f "$src" ] || {
        echo -e "${RED}❌ No existe el vídeo: $src${NC}" >&2
        return 1
      }
      case "${src,,}" in
        *.mp4) ;;
        *)
          echo -e "${RED}❌ Para cargar vídeo usa un .mp4 ya procesado: $src${NC}" >&2
          return 1
          ;;
      esac
      if [ -z "$thumb" ] || [ ! -f "$thumb" ]; then
        thumb="${src%.*}.thm"
        [ -f "$thumb" ] || thumb="${src%.*}.THM"
      fi
      ;;
    *)
      echo -e "${RED}❌ Tipo desconocido: $type${NC}" >&2
      return 1
      ;;
  esac

  echo ""
  case "$type" in
    gba) echo -e "${YELLOW}¿Copiar a PSP/GAME y marcarlo como Juego en psp5? [s/N]:${NC}" ;;
    ps1) echo -e "${YELLOW}¿Copiar a PSP/GAME? [s/N]:${NC}" ;;
    video) echo -e "${YELLOW}¿Copiar a VIDEO? [s/N]:${NC}" ;;
  esac
  read -r resp || return 1
  [[ "${resp,,}" == "s" ]] || return 1

  if [ -n "${PSP_DETECTED_ROOT:-}" ] && [ -d "$PSP_DETECTED_ROOT/PSP/GAME" ]; then
    root="$PSP_DETECTED_ROOT"
  else
    root="$(wait_for_psp)" || return 1
    PSP_DETECTED_ROOT="$root"
  fi
  echo -e "${BOLD}PSP detectada en:${NC} $root"

  if [ "$type" = video ]; then
    dir="$root/VIDEO"
    mkdir -p "$dir" || return 1
    dest="$dir/$(basename "$src")"
    cp "$src" "$dest" || return 1
    if [ -f "$thumb" ]; then
      cp "$thumb" "${dest%.*}.thm" || return 1
    else
      echo -e "${YELLOW}⚠️  Sin miniatura .thm; el vídeo se copia igual.${NC}" >&2
    fi
    echo -e "${GREEN}✅ Copiado a $dest${NC}"
  else
    key="$(basename "$src")"
    dest="$root/PSP/GAME/$key"
    mkdir -p "$root/PSP/GAME" || return 1
    cp -rT "$src" "$dest" || return 1
    if [ "$type" = gba ]; then
      mkdir -p "$root/PSP5" || return 1
      moved="$root/PSP5/moved.txt"
      if ! grep -Fxq "$key" "$moved" 2>/dev/null; then
        printf '%s\n' "$key" >> "$moved" || return 1
      fi
      echo -e "${GREEN}✅ Copiado a $dest y marcado en PSP5/moved.txt${NC}"
    else
      echo -e "${GREEN}✅ Copiado a $dest${NC}"
    fi
  fi
  sync
  log_line "carga tipo=$type origen=$src destino=$dest"
  echo -e "   Reinicia psp5 (o el PSP) para que lo detecte."
  return 0
}

usage() {
  cat <<EOF
Uso:
  ./psp_factory.sh
      Convierte un archivo de games/.

  ./psp_factory.sh --install <tipo> <ruta>
  ./psp_factory.sh --cargar  <tipo> <ruta>
      Copia a la PSP algo ya procesado, sin reconvertir.

      Tipos y destino:
        gba    -> PSP/GAME/<carpeta> + PSP5/moved.txt
        ps1    -> PSP/GAME/<carpeta>
        video  -> VIDEO/<nombre>.mp4 (+ .thm)

      Ejemplos:
        ./psp_factory.sh --install gba "games/procesados/POKEMON EMERBPES"
        ./psp_factory.sh --install ps1 "games/procesados/SLUS00106"
        ./psp_factory.sh --install video "games/procesados/video_psp.mp4"

      Variables:
        PSP_ROOT=/media/jhonayo/disk
        PSP_MOUNT_WAIT=60   (segundos de espera; por defecto 30; 0 = no esperar)
EOF
}

trap 'log_line "error inesperado archivo=${ARCHIVO:-?}"; fix_permissions; echo ""; echo "❌ Error inesperado en línea $LINENO. Proceso interrumpido."' ERR

# ─────────────────────────────────────────────
# CARPETAS DE TRABAJO (se crean si no existen)
# ─────────────────────────────────────────────
mkdir -p "$GAMES_DIR" "$OUTPUT_DIR"

# ─────────────────────────────────────────────
# MODO CARGA (--install / --cargar)
# ─────────────────────────────────────────────
MODE="convert"
INSTALL_TYPE=""
INSTALL_SOURCE=""

if [ $# -gt 0 ]; then
  case "$1" in
    --install | --cargar)
      MODE="install"
      shift
      if [ $# -lt 2 ]; then
        echo -e "${RED}❌ Faltan argumentos para --install.${NC}" >&2
        usage >&2
        exit 1
      fi
      INSTALL_TYPE="${1,,}"
      INSTALL_SOURCE="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo -e "${RED}❌ Opción no reconocida: $1${NC}" >&2
      usage >&2
      exit 1
      ;;
  esac
fi

if [ "$MODE" = "install" ]; then
  case "$INSTALL_TYPE" in
    gba | ps1 | video) ;;
    *)
      echo -e "${RED}❌ Tipo inválido: $INSTALL_TYPE (usa gba, ps1 o video).${NC}" >&2
      exit 1
      ;;
  esac
  if [ -e "$INSTALL_SOURCE" ]; then
    SRC="$INSTALL_SOURCE"
  elif [ -e "$OUTPUT_DIR/$INSTALL_SOURCE" ]; then
    SRC="$OUTPUT_DIR/$INSTALL_SOURCE"
  else
    echo -e "${RED}❌ No existe: $INSTALL_SOURCE${NC}" >&2
    exit 1
  fi
  if install_processed "$INSTALL_TYPE" "$SRC"; then
    exit 0
  else
    echo -e "${RED}❌ No se pudo cargar en la PSP.${NC}" >&2
    echo -e "   Revisa el mensaje anterior o conecta la PSP en modo USB." >&2
    exit 1
  fi
fi

# ─────────────────────────────────────────────
# LISTAR ARCHIVOS SOPORTADOS
# ─────────────────────────────────────────────
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo -e "${BOLD}${CYAN}       🎮 PSP Factory - Conversor       ${NC}"
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo ""

mapfile -t ARCHIVOS < <(find "$GAMES_DIR" -maxdepth 1 -type f \( \
  -iname "*.gba" \
  -o -iname "*.bin" \
  -o -iname "*.cue" \
  -o -iname "*.mp4" \
  -o -iname "*.mkv" \
  \) | sort | xargs -I{} basename {})

if [ ${#ARCHIVOS[@]} -eq 0 ]; then
  echo -e "${YELLOW}⚠️  No hay archivos soportados en games/${NC}"
  echo -e "   Copia ahí los archivos a convertir (.gba, .bin, .cue, .mp4, .mkv)."
  echo -e "   Las salidas se generarán en games/procesados/."
  exit 0
fi

echo -e "${BOLD}Archivos disponibles en games/:${NC}"
echo ""
for i in "${!ARCHIVOS[@]}"; do
  NUM=$((i + 1))
  ARCHIVO="${ARCHIVOS[$i]}"
  EXT="${ARCHIVO##*.}"
  case "${EXT,,}" in
  gba) ICONO="🎮" ;;
  bin | cue) ICONO="💿" ;;
  mp4 | mkv) ICONO="🎬" ;;
  *) ICONO="📄" ;;
  esac
  echo -e "  ${CYAN}[$NUM]${NC} $ICONO $ARCHIVO"
done

echo ""
echo -e "${YELLOW}Ingresa el número del archivo a procesar:${NC} "
read -r SELECCION

# Validar que es un número válido
if ! [[ "$SELECCION" =~ ^[0-9]+$ ]] || [ "$SELECCION" -lt 1 ] || [ "$SELECCION" -gt ${#ARCHIVOS[@]} ]; then
  echo -e "${RED}❌ Selección inválida.${NC}"
  exit 1
fi

ARCHIVO="${ARCHIVOS[$((SELECCION - 1))]}"
EXT="${ARCHIVO##*.}"

echo ""
echo -e "${BOLD}Archivo seleccionado:${NC} $ARCHIVO"
echo ""
log_line "inicio archivo=$ARCHIVO tipo=$EXT"

# ─────────────────────────────────────────────
# OPCIÓN DE BUILD
# ─────────────────────────────────────────────
echo -e "${YELLOW}¿Reconstruir imagen Docker? (recomendado solo si cambiaste el Dockerfile) [s/N]:${NC} "
read -r BUILD_RESP
if [[ "${BUILD_RESP,,}" == "s" ]]; then
  echo -e "${CYAN}🔨 Construyendo imagen Docker...${NC}"
  docker build -t psp-factory "$SCRIPT_DIR"
  echo -e "${GREEN}✅ Imagen construida correctamente.${NC}"
  echo ""
elif ! docker image inspect psp-factory >/dev/null 2>&1; then
  echo -e "${CYAN}🔨 La imagen psp-factory no existe; construyéndola...${NC}"
  docker build -t psp-factory "$SCRIPT_DIR"
  echo -e "${GREEN}✅ Imagen construida correctamente.${NC}"
  echo ""
fi

# ─────────────────────────────────────────────
# PROCESAR SEGÚN EXTENSIÓN
# ─────────────────────────────────────────────
case "${EXT,,}" in

# ── GBA ──────────────────────────────────
gba)
  echo -e "${CYAN}🎮 Juego de GBA detectado.${NC}"
  echo ""

  # Verificar si está en gamedb.py
  ICON0_ARG=""
  PIC0_ARG=""
  PIC1_ARG=""
  ADAPTADO="no"
  INSTALADO="no"

  echo -e "${YELLOW}¿Deseas agregar imágenes personalizadas? [s/N]:${NC} "
  read -r CON_IMG

  if [[ "${CON_IMG,,}" == "s" ]]; then
    echo ""
    echo -e "${BOLD}Ingresa los links de las imágenes (deja vacío para omitir):${NC}"
    echo ""

    echo -e "  ${CYAN}🖼️  Icono cuadrado (ICON0 - 144x80px):${NC} "
    read -r ICON0_INPUT
    [ -n "$ICON0_INPUT" ] && ICON0_ARG="--icon0 \"$ICON0_INPUT\""

    echo ""
    echo -e "  ${CYAN}🖼️  Imagen de fondo pequeña (PIC0 - 310x180px):${NC} "
    read -r PIC0_INPUT
    [ -n "$PIC0_INPUT" ] && PIC0_ARG="--pic0 \"$PIC0_INPUT\""

    echo ""
    echo -e "  ${CYAN}🖼️  Imagen de fondo grande (PIC1 - 480x272px):${NC} "
    read -r PIC1_INPUT
    [ -n "$PIC1_INPUT" ] && PIC1_ARG="--pic1 \"$PIC1_INPUT\""
  fi

  echo ""
  echo -e "${YELLOW}¿Título para psp5? (vacío = automático: mapa, cabecera del ROM o carpeta):${NC} "
  read -r PSP5_TITLE_INPUT

  echo ""
  echo -e "${CYAN}⚙️  Procesando juego...${NC}"
  echo ""

  DIRS_BEFORE=$(mktemp)
  find "$OUTPUT_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort > "$DIRS_BEFORE"
  MARKER=$(mktemp "$OUTPUT_DIR/.psp5_marker.XXXXXX")

  if docker run --rm \
    -v "$GAMES_DIR:/app/games" \
    -v "$SCRIPT_DIR:/app/factory:ro" \
    psp-factory \
    bash -c "cd gba2psp && python3 gba2psp.py \
                --psp-game-dir /app/games/procesados \
                $ICON0_ARG $PIC0_ARG $PIC1_ARG \
                \"/app/games/$ARCHIVO\""; then
    echo ""
    echo -e "${GREEN}✅ Juego procesado correctamente.${NC}"
  else
    rm -f "$DIRS_BEFORE" "$MARKER"
    echo ""
    echo -e "${RED}❌ El procesamiento falló. Revisa los mensajes de error arriba.${NC}"
    log_line "error archivo=$ARCHIVO tipo=$EXT"
    fix_permissions
    exit 1
  fi

  # Detectar la carpeta generada: por diferencia de directorios; si se regeneró
  # una existente, por los EBOOT/PBOOT modificados después del marcador.
  detect_new_dirs "$DIRS_BEFORE" "$MARKER"
  rm -f "$DIRS_BEFORE" "$MARKER"

  if [ ${#NEW_DIRS[@]} -eq 0 ]; then
    echo -e "${YELLOW}⚠️  No pude detectar la carpeta generada; revisa games/procesados/ manualmente.${NC}"
  else
    for REL in "${NEW_DIRS[@]}"; do
      echo ""
      echo -e "${CYAN}🔧 Adaptando ${BOLD}$REL${NC}${CYAN} para psp5...${NC}"
      if docker run --rm \
        -v "$GAMES_DIR:/app/games" \
        -v "$SCRIPT_DIR:/app/factory:ro" \
        -e PSP5_TITLE="$PSP5_TITLE_INPUT" \
        psp-factory python3 /app/factory/tools/psp5_compat.py "/app/games/procesados/$REL"; then
        echo -e "${GREEN}✅ Título y carátula listos.${NC}"
        ADAPTADO="si"
      else
        echo -e "${YELLOW}⚠️  No se pudo adaptar; el juego sigue funcionando, pero sin título/carátula.${NC}"
      fi
      echo -e "   Para la pestaña Juegos: pulsa ${BOLD}□${NC} en psp5 o añade ${BOLD}$REL${NC} a ${BOLD}PSP5/moved.txt${NC}."
    done
  fi

  # Carga en la PSP: GBA y PS1 comparten destino; solo GBA se marca en moved.txt.
  if [ ${#NEW_DIRS[@]} -gt 0 ]; then
    INSTALADO="no"
    for REL in "${NEW_DIRS[@]}"; do
      if install_processed gba "$OUTPUT_DIR/$REL"; then
        INSTALADO="si"
      else
        echo -e "   Cárgala después con: ${BOLD}./psp_factory.sh --install gba \"games/procesados/$REL\"${NC}"
      fi
    done
  else
    echo -e "   Copia la carpeta generada en ${BOLD}games/procesados/${NC} a ${BOLD}/PSP/GAME/${NC} en tu memoria."
  fi

  if [ ${#NEW_DIRS[@]} -eq 0 ]; then
    log_line "gba archivo=$ARCHIVO salida=desconocida adaptado=no instalado=no"
  else
    for REL in "${NEW_DIRS[@]}"; do
      log_line "gba archivo=$ARCHIVO salida=games/procesados/$REL titulo=${PSP5_TITLE_INPUT:-auto} adaptado=$ADAPTADO instalado=$INSTALADO"
    done
  fi
  ;;

# ── VIDEO ─────────────────────────────────
mp4 | mkv)
  echo -e "${CYAN}🎬 Video detectado.${NC}"
  echo ""
  echo -e "${CYAN}⚙️  Convirtiendo video para PSP...${NC}"
  echo -e "   Resolución: 480x272 | Video: 500kbps | Audio: 128kbps"
  echo ""

  SALIDA="${ARCHIVO%.*}_psp.mp4"
  MINIATURA="${ARCHIVO%.*}_psp.thm"

  if docker run --rm -v "$GAMES_DIR:/app/games" psp-factory \
    bash -c "
                ffmpeg -y -i \"/app/games/$ARCHIVO\" \
                    -c:v libx264 -profile:v main -level 2.1 \
                    -vf \"scale=480:272,setsar=1\" -pix_fmt yuv420p \
                    -x264-params 'ref=3:bframes=1' \
                    -crf 20 -maxrate 500k -bufsize 2M \
                    -c:a aac -b:a 128k -ar 44100 -ac 2 \
                    -f mp4 \"/app/games/procesados/$SALIDA\" && \
                ffmpeg -y -i \"/app/games/$ARCHIVO\" \
                    -ss 00:02:00 -vframes 1 -s 160x120 -f image2 -update 1 \"/app/games/procesados/$MINIATURA\"
            "; then
    if [ ! -s "$OUTPUT_DIR/$SALIDA" ]; then
      echo ""
      echo -e "${RED}❌ No se generó el MP4; revisa el error de ffmpeg.${NC}"
      log_line "error archivo=$ARCHIVO tipo=$EXT"
      exit 1
    fi
    if [ ! -s "$OUTPUT_DIR/$MINIATURA" ]; then
      echo -e "${YELLOW}⚠️  No se generó la miniatura; el vídeo sí.${NC}"
    fi
    echo ""
    echo -e "${GREEN}✅ Video convertido correctamente.${NC}"
    echo -e "   Archivo: ${BOLD}games/procesados/$SALIDA${NC}"
    echo -e "   Miniatura: ${BOLD}games/procesados/$MINIATURA${NC}"

    if install_processed video "$OUTPUT_DIR/$SALIDA" "$OUTPUT_DIR/$MINIATURA"; then
      INSTALADO="si"
    else
      INSTALADO="no"
      echo ""
      echo -e "   Colócalo en ${BOLD}/VIDEO/${NC} o cárgalo después con:"
      echo -e "   ${BOLD}./psp_factory.sh --install video \"games/procesados/$SALIDA\"${NC}"
    fi
    log_line "video archivo=$ARCHIVO salida=games/procesados/$SALIDA miniatura=games/procesados/$MINIATURA instalado=$INSTALADO"
  else
    echo ""
    echo -e "${RED}❌ La conversión falló. Revisa los mensajes de error arriba.${NC}"
    log_line "error archivo=$ARCHIVO tipo=$EXT"
    fix_permissions
    exit 1
  fi
  ;;

  # ── PS1 ──────────────────────────────────
bin | cue)
  echo -e "${CYAN}💿 Juego de PS1 detectado.${NC}"
  echo ""
  echo -e "${CYAN}⚙️  Procesando juego...${NC}"
  echo ""

  DIRS_BEFORE=$(mktemp)
  find "$OUTPUT_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort > "$DIRS_BEFORE"
  MARKER=$(mktemp "$OUTPUT_DIR/.psp5_marker.XXXXXX")

  if docker run --rm -v "$GAMES_DIR:/app/games" psp-factory \
    bash -c "cd pop-fe && python3 pop-fe.py --psp-dir /app/games/procesados \"/app/games/$ARCHIVO\""; then
    echo ""
    echo -e "${GREEN}✅ Juego procesado correctamente.${NC}"

    detect_new_dirs "$DIRS_BEFORE" "$MARKER"
    rm -f "$DIRS_BEFORE" "$MARKER"

    if [ ${#NEW_DIRS[@]} -eq 0 ]; then
      echo -e "${YELLOW}⚠️  No pude detectar la carpeta generada; revisa games/procesados/ manualmente.${NC}"
      log_line "ps1 archivo=$ARCHIVO salida=desconocida instalado=no"
    else
      INSTALADO="no"
      for REL in "${NEW_DIRS[@]}"; do
        if install_processed ps1 "$OUTPUT_DIR/$REL"; then
          INSTALADO="si"
        else
          echo -e "   Cárgala después con: ${BOLD}./psp_factory.sh --install ps1 \"games/procesados/$REL\"${NC}"
        fi
      done
      for REL in "${NEW_DIRS[@]}"; do
        log_line "ps1 archivo=$ARCHIVO salida=games/procesados/$REL instalado=$INSTALADO"
      done
    fi
  else
    rm -f "$DIRS_BEFORE" "$MARKER"
    echo ""
    echo -e "${RED}❌ El procesamiento falló. Revisa los mensajes de error arriba.${NC}"
    log_line "error archivo=$ARCHIVO tipo=$EXT"
    fix_permissions
    exit 1
  fi
  ;;

*)
  echo -e "${RED}❌ Formato no soportado: .$EXT${NC}"
  exit 1
  ;;
esac

fix_permissions

echo ""
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo -e "${GREEN}  🎮 Proceso terminado. Revisa games/procesados/${NC}"
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo ""
