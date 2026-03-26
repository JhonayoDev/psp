#!/bin/bash
set -e
trap 'echo ""; echo "❌ Error inesperado en línea $LINENO. Proceso interrumpido."' ERR

# ─────────────────────────────────────────────
# COLORES
# ─────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

EXCHANGE_DIR="$(pwd)/psp_exchange"

# ─────────────────────────────────────────────
# VERIFICAR QUE EXISTE LA CARPETA psp_exchange
# ─────────────────────────────────────────────
if [ ! -d "$EXCHANGE_DIR" ]; then
  echo -e "${RED}❌ No se encontró la carpeta psp_exchange/${NC}"
  exit 1
fi

# ─────────────────────────────────────────────
# LISTAR ARCHIVOS SOPORTADOS
# ─────────────────────────────────────────────
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo -e "${BOLD}${CYAN}       🎮 PSP Factory - Conversor       ${NC}"
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo ""

mapfile -t ARCHIVOS < <(find "$EXCHANGE_DIR" -maxdepth 1 -type f \( \
  -iname "*.gba" \
  -o -iname "*.bin" \
  -o -iname "*.cue" \
  -o -iname "*.mp4" \
  -o -iname "*.mkv" \
  \) | sort | xargs -I{} basename {})

if [ ${#ARCHIVOS[@]} -eq 0 ]; then
  echo -e "${RED}❌ No hay archivos soportados en psp_exchange/${NC}"
  echo -e "   Formatos soportados: .gba, .mp4, .mkv"
  exit 1
fi

echo -e "${BOLD}Archivos disponibles en psp_exchange/:${NC}"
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
  docker build -t psp-factory .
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
  echo -e "${CYAN}⚙️  Procesando juego...${NC}"
  echo ""

  if docker run --rm -v "$EXCHANGE_DIR:/app/exchange" psp-factory \
    bash -c "cd gba2psp && python3 gba2psp.py \
                --psp-game-dir /app/exchange \
                $ICON0_ARG $PIC0_ARG $PIC1_ARG \
                \"/app/exchange/$ARCHIVO\""; then
    echo ""
    echo -e "${GREEN}✅ Juego procesado correctamente.${NC}"
    echo -e "   Copia la carpeta generada en ${BOLD}psp_exchange/${NC} a ${BOLD}/PSP/GAME/${NC} en tu memoria."
  else
    echo ""
    echo -e "${RED}❌ El procesamiento falló. Revisa los mensajes de error arriba.${NC}"
    exit 1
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

  if docker run --rm -v "$EXCHANGE_DIR:/app/exchange" psp-factory \
    bash -c "
                ffmpeg -i \"/app/exchange/$ARCHIVO\" \
                    -c:v libx264 -profile:v main -level 2.1 \
                    -s 480x272 -pix_fmt yuv420p \
                    -x264-params 'ref=3:bframes=1' \
                    -crf 20 -maxrate 500k -bufsize 2M \
                    -c:a aac -b:a 128k -ar 44100 -ac 2 \
                    -f mp4 \"/app/exchange/$SALIDA\" && \
                ffmpeg -i \"/app/exchange/$ARCHIVO\" \
                    -ss 00:02:00 -vframes 1 -s 160x120 -f image2 \"/app/exchange/$MINIATURA\"
            "; then
    echo ""
    echo -e "${GREEN}✅ Video convertido correctamente.${NC}"
    echo -e "   Archivo: ${BOLD}$SALIDA${NC}"
    echo -e "   Miniatura: ${BOLD}$MINIATURA${NC}"
    echo ""
    echo -e "   Coloca el video en ${BOLD}/MP_ROOT/100MNV01/${NC} en tu memoria PSP."
    echo -e "   Renómbralo como ${BOLD}M4V00001.MP4${NC} (o M4V00002, etc.)"
  else
    echo ""
    echo -e "${RED}❌ La conversión falló. Revisa los mensajes de error arriba.${NC}"
    exit 1
  fi
  ;;

  # ── PS1 ──────────────────────────────────
bin | cue)
  echo -e "${CYAN}💿 Juego de PS1 detectado.${NC}"
  echo ""
  echo -e "${CYAN}⚙️  Procesando juego...${NC}"
  echo ""
  if docker run --rm -v "$EXCHANGE_DIR:/app/exchange" psp-factory \
    bash -c "cd pop-fe && python3 pop-fe.py --psp-dir /app/exchange \"/app/exchange/$ARCHIVO\""; then
    echo ""
    echo -e "${GREEN}✅ Juego procesado correctamente.${NC}"
    echo -e "   Copia la carpeta generada en ${BOLD}psp_exchange/${NC} a ${BOLD}/PSP/GAME/${NC} en tu memoria."
  else
    echo ""
    echo -e "${RED}❌ El procesamiento falló. Revisa los mensajes de error arriba.${NC}"
    exit 1
  fi
  ;;

*)
  echo -e "${RED}❌ Formato no soportado: .$EXT${NC}"
  exit 1
  ;;
esac

echo ""
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo -e "${GREEN}  🎮 Proceso terminado. Revisa psp_exchange/${NC}"
echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}"
echo ""
