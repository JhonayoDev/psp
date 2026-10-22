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

trap 'fix_permissions; echo ""; echo "❌ Error inesperado en línea $LINENO. Proceso interrumpido."' ERR

# ─────────────────────────────────────────────
# CARPETAS DE TRABAJO (se crean si no existen)
# ─────────────────────────────────────────────
mkdir -p "$GAMES_DIR" "$OUTPUT_DIR"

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
    fix_permissions
    exit 1
  fi

  # Detectar la carpeta generada: por diferencia de directorios; si se regeneró
  # una existente, por los EBOOT/PBOOT modificados después del marcador.
  DIRS_AFTER=$(mktemp)
  find "$OUTPUT_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort > "$DIRS_AFTER"
  mapfile -t NEW_DIRS < <(comm -13 "$DIRS_BEFORE" "$DIRS_AFTER")
  rm -f "$DIRS_BEFORE" "$DIRS_AFTER"

  if [ ${#NEW_DIRS[@]} -eq 0 ]; then
    mapfile -t NEW_DIRS < <(find "$OUTPUT_DIR" -maxdepth 2 \
      \( -name EBOOT.PBP -o -name PBOOT.PBP \) -newer "$MARKER" -printf '%h\0' \
      | xargs -0 -r -n1 basename | sort -u)
  fi
  rm -f "$MARKER"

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
      else
        echo -e "${YELLOW}⚠️  No se pudo adaptar; el juego sigue funcionando, pero sin título/carátula.${NC}"
      fi
      echo -e "   Para la pestaña Juegos: pulsa ${BOLD}□${NC} en psp5 o añade ${BOLD}$REL${NC} a ${BOLD}PSP5/moved.txt${NC}."
    done
  fi

  # Si la PSP está montada, ofrecer copiarla y marcarla como Juego.
  # PSP_ROOT se puede forzar por entorno si el montaje está en otra ruta.
  PSP_ROOT="${PSP_ROOT:-}"
  if [ -z "$PSP_ROOT" ]; then
    for cand in "/media/$USER/disk" "/media/$USER"/* "/run/media/$USER"/*; do
      if [ -d "$cand/PSP/GAME" ]; then PSP_ROOT="$cand"; break; fi
    done
  fi
  if [ -n "$PSP_ROOT" ] && [ ${#NEW_DIRS[@]} -gt 0 ]; then
    echo ""
    echo -e "${BOLD}PSP detectada en:${NC} $PSP_ROOT"
    echo -e "${YELLOW}¿Copiar a PSP/GAME y marcarlo como Juego en psp5? [s/N]:${NC} "
    read -r INSTALL_RESP
    if [[ "${INSTALL_RESP,,}" == "s" ]]; then
      for REL in "${NEW_DIRS[@]}"; do
        KEY="$(basename "$REL")"
        DST="$PSP_ROOT/PSP/GAME/$KEY"
        mkdir -p "$PSP_ROOT/PSP/GAME" "$PSP_ROOT/PSP5"
        cp -rT "$OUTPUT_DIR/$REL" "$DST"
        MOVED="$PSP_ROOT/PSP5/moved.txt"
        if ! grep -Fxq "$KEY" "$MOVED" 2>/dev/null; then
          printf '%s\n' "$KEY" >> "$MOVED"
        fi
        echo -e "${GREEN}✅ Copiado a $DST y marcado en PSP5/moved.txt${NC}"
      done
      sync
      echo -e "   Reinicia psp5 (o el PSP) para que lo detecte."
    else
      echo -e "   Copia la carpeta generada en ${BOLD}games/procesados/${NC} a ${BOLD}/PSP/GAME/${NC}."
    fi
  else
    echo -e "   Copia la carpeta generada en ${BOLD}games/procesados/${NC} a ${BOLD}/PSP/GAME/${NC} en tu memoria."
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
                ffmpeg -i \"/app/games/$ARCHIVO\" \
                    -c:v libx264 -profile:v main -level 2.1 \
                    -s 480x272 -pix_fmt yuv420p \
                    -x264-params 'ref=3:bframes=1' \
                    -crf 20 -maxrate 500k -bufsize 2M \
                    -c:a aac -b:a 128k -ar 44100 -ac 2 \
                    -f mp4 \"/app/games/procesados/$SALIDA\" && \
                ffmpeg -i \"/app/games/$ARCHIVO\" \
                    -ss 00:02:00 -vframes 1 -s 160x120 -f image2 \"/app/games/procesados/$MINIATURA\"
            "; then
    echo ""
    echo -e "${GREEN}✅ Video convertido correctamente.${NC}"
    echo -e "   Archivo: ${BOLD}games/procesados/$SALIDA${NC}"
    echo -e "   Miniatura: ${BOLD}games/procesados/$MINIATURA${NC}"
    echo ""
    echo -e "   Coloca el video en ${BOLD}/MP_ROOT/100MNV01/${NC} en tu memoria PSP."
    echo -e "   Renómbralo como ${BOLD}M4V00001.MP4${NC} (o M4V00002, etc.)"
  else
    echo ""
    echo -e "${RED}❌ La conversión falló. Revisa los mensajes de error arriba.${NC}"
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
  if docker run --rm -v "$GAMES_DIR:/app/games" psp-factory \
    bash -c "cd pop-fe && python3 pop-fe.py --psp-dir /app/games/procesados \"/app/games/$ARCHIVO\""; then
    echo ""
    echo -e "${GREEN}✅ Juego procesado correctamente.${NC}"
    echo -e "   Copia la carpeta generada en ${BOLD}games/procesados/${NC} a ${BOLD}/PSP/GAME/${NC} en tu memoria."
  else
    echo ""
    echo -e "${RED}❌ El procesamiento falló. Revisa los mensajes de error arriba.${NC}"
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
