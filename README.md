# PSP Factory

Convierte ROMs de GBA, juegos de PS1 y vídeos a un formato que la PSP entiende,
y deja los juegos de GBA listos para que **psp5** muestre título, carátula y la
pestaña correcta.

El trabajo pesado ocurre en Docker. En el host solo se ejecuta
`psp_factory.sh` y, al final, un pequeño post-procesador que adapta los paquetes
de GBA a psp5.

## Requisitos

- Linux con Bash 4+, `find`, `mapfile` y GNU coreutils (`cp -rT`).
- Docker.
- PSP con **ARK-4** o **ARK-5**, cable USB y memory stick.
- psp5 instalado como app (`PSP/GAME/PSP5`) o como launcher de ARK.

La imagen `psp-factory` no se versiona: se construye desde el `Dockerfile` y
trae Python, Pillow, gba2psp, pop-fe, ffmpeg y TempGBA. Si acabas de clonar el
repositorio, constrúyela una vez (ver [Imagen Docker](#imagen-docker)); el
script también la construye sola si detecta que falta.

## Imagen Docker

### Construirla o reconstruirla

Desde la carpeta `psp/` (donde está el `Dockerfile`):

```bash
docker build -t psp-factory .
```

La primera construcción tarda varios minutos y necesita red: descarga la imagen
base, instala Python, Pillow y ffmpeg, y clona gba2psp, pop-fe, TempGBA y
atracdenc. Para reconstruir desde cero (por ejemplo, tras cambiar el
`Dockerfile`):

```bash
docker build --no-cache -t psp-factory .
```

El script también puede reconstruirla: responde `s` a
`¿Reconstruir imagen Docker?`. Para comprobar que existe:

```bash
docker image inspect psp-factory >/dev/null && echo "imagen OK"
```

Para borrarla y recrearla:

```bash
docker rmi psp-factory
docker build -t psp-factory .
```

### Usarla

El uso normal es el script, que monta `games/` dentro del contenedor:

```bash
mkdir -p games
cp /ruta/mi-juego.gba games/
./psp_factory.sh
```

Prueba rápida de que la imagen tiene las herramientas:

```bash
docker run --rm psp-factory bash -c 'python3 --version && ffmpeg -version | head -1'
```

## Estructura

```text
psp/
├── Dockerfile
├── psp_factory.sh
├── games/                 # ROMs de entrada (no se versiona)
│   └── procesados/        # salidas generadas (no se versiona)
└── tools/
    ├── psp5_compat.py     # adapta los paquetes de GBA a psp5
    └── psp5_titles.json   # títulos amigables por carpeta o código de juego
```

El script crea `games/` y `games/procesados/` si no existen. Deja los archivos
a convertir en `games/`; las salidas van a `games/procesados/`. Todo `games/`
está ignorado por git, así que los ROMs y los juegos procesados no se suben al
repositorio. Ejecuta el script desde la raíz del proyecto (usa `games/` del
directorio actual).

La carpeta antigua `psp_exchange/` ya no se usa; si la encuentras, puedes
borrarla.

## Uso rápido

Si es la primera vez (o acabas de clonar), construye la imagen:

```bash
docker build -t psp-factory .
```

Después:

```bash
mkdir -p games
cp /ruta/mi-juego.gba games/
./psp_factory.sh
```

El script muestra los archivos de `games/`, pide elegir uno y luego pregunta:

1. Si quieres reconstruir la imagen Docker (normalmente `n`).
2. Si quieres añadir imágenes personalizadas (GBA).
3. Un título opcional para psp5 (vacío = automático).
4. Al terminar, si detecta la PSP montada, si quieres cargarlo (GBA/PS1 a
   `PSP/GAME`; vídeo a `VIDEO`). Si no la detecta, espera 30 s y te muestra el
   comando para hacerlo después.
5. Si no lo cargaste, usa `--install <tipo> <ruta>` sin reconvertir (ver
   [Carga en la PSP](#carga-en-la-psp)).

## Formatos y flujo

### GBA (`.gba`)

1. `gba2psp` crea en `games/procesados/` una carpeta con el nombre del ROM y su
   código (por ejemplo `POKEMON EMERBPES`). Dentro van `EBOOT.PBP` (TempGBA),
   `PBOOT.PBP` (metadatos), `roms/game.gba`, etc.
2. `tools/psp5_compat.py` adapta el paquete para psp5:
   - escribe el título real en el `PARAM.SFO` de `EBOOT.PBP` y `PBOOT.PBP`;
   - incrusta en `EBOOT.PBP` una `ICON0` de 144×80 (icono sobre el fondo) y la
     `PIC0`/`PIC1` del `PBOOT`;
   - si el `PBOOT` no tiene `PIC1`, genera un fondo a partir del icono;
   - **no toca** `DATA.PSP` ni `DATA.PSAR`;
   - mantiene `CATEGORY=MG`, que es lo que psp5 necesita para lanzarlo como
     homebrew;
   - es idempotente: ejecutarlo otra vez deja los mismos bytes.
3. Si aceptas el prompt final, el script copia `games/procesados/<carpeta>` a
   `PSP/GAME/<carpeta>/` y añade `<carpeta>` a `PSP5/moved.txt`. Si no,
   puedes cargarlo después con `--install gba`.

No renombres la carpeta generada: psp5 usa su nombre como clave para la
carátula (`PSP5/covers/<carpeta>.ico/.bg`) y para `moved.txt`.

### PS1 (`.bin`, `.cue`)

`pop-fe` genera la carpeta del juego en `games/procesados/`. Si hay PSP
montada, el script ofrece copiarla a `PSP/GAME/`; si no, cópiala a mano o con
`--install ps1`. Estos juegos tienen `CATEGORY=ME`, así que psp5 los muestra
como **PS1** y los lanza por POPS.

### Vídeo (`.mp4`, `.mkv`)

`ffmpeg` genera en `games/procesados/` un MP4 480×272 (H.264 Main + AAC, SAR
1:1) y una miniatura `.thm`. Si hay PSP montada, el script ofrece copiarlo a la
carpeta `VIDEO/` de la memory stick conservando el nombre (`<nombre>.mp4` +
`<nombre>.thm`). Si no, copia el MP4 a mano o usa `--install video`.

Evita la ruta antigua `MP_ROOT/100MNV01/M4Vxxxxx.MP4`: es el formato *Memory
Stick Video* y un MP4 estándar de ffmpeg puede ser rechazado con «el tipo de
datos no es compatible» aunque el códec sea correcto. `VIDEO/` (firmware 2.80+)
acepta MP4 H.264 normales y cualquier nombre de archivo; es la misma carpeta
donde funciona `cap1_psp.mp4`.

## Compatibilidad con psp5

psp5 tiene varias particularidades que obligaron a este post-procesado:

- Solo busca juegos en `PSP/GAME/<carpeta>/EBOOT.PBP` y en `ISO/`.
- **No lee `PBOOT.PBP`**; gba2psp guarda ahí el título y las imágenes.
- Si el `TITLE` del `EBOOT` está vacío, psp5 reemplaza el nombre de la carpeta
  con esa cadena vacía.
- `CATEGORY=MG` se clasifica como homebrew y aparece en **Apps**.
- La etiqueta “APP” está fijada por tipo en `src/ui.c` (`ENTRY_HOMEBREW`);
  “PS1” es `ENTRY_POPS`. No es configurable; cambiarla requeriría un fork de
  psp5, que no se mantiene en este proyecto.

Por eso el post-procesador escribe el título y el arte **dentro del EBOOT** y
deja que la pestaña Juegos se resuelva con `PSP5/moved.txt`.

### Pestaña Juegos

Un juego de GBA aparece en **Apps** por defecto. Para pasarlo a **Juegos**:

- seleccionarlo y pulsar **□** (opción de mover a la otra pestaña), o
- añadir el nombre exacto de la carpeta a `PSP5/moved.txt` y reiniciar psp5.

`moved.txt` se lee al arrancar. Si el script instaló el juego y escribió la
clave, reinicia psp5 (o el PSP) para que lo detecte. Si copiaste a mano y no
pulsaste □, se quedará en Apps.

### Etiqueta APP / PS1

- GBA → `CATEGORY=MG` → `ENTRY_HOMEBREW` → **APP**.
- PS1 → `CATEGORY=ME` → `ENTRY_POPS` → **PS1**.
- PSP ISO → `ENTRY_ISO` → **PSP**.

“APP” no significa que esté mal: significa que se ejecuta como homebrew (en
este caso, a través de TempGBA). El juego sigue apareciendo en Juegos con su
título y carátula. Cambiar esa etiqueta a “GBA” requeriría modificar psp5 y
recompilarlo en cada actualización; no se hace en este proyecto.

## Dónde va cada cosa en la PSP

| Contenido | Ruta en la memory stick |
|---|---|
| GBA, homebrew, PSN y PS1 | `PSP/GAME/<carpeta>/` |
| PSP ISO/CSO/ZSO | `ISO/` (máximo una subcarpeta) |
| Vídeo MP4 | `VIDEO/` |
| Música | `MUSIC/` |

## Carga en la PSP

La carga está centralizada: el script elige el destino y el nombre según el
tipo de archivo. Al terminar una conversión pregunta si quieres cargarlo; si la
PSP no está montada, espera 30 s (solo si hay terminal) y, si no aparece, te
deja el comando para hacerlo después.

| Tipo | Destino | Nombre / extra |
|---|---|---|
| GBA | `<PSP>/PSP/GAME/` | `<carpeta>` + clave en `PSP5/moved.txt` |
| PS1 | `<PSP>/PSP/GAME/` | `<carpeta>` (sin `moved.txt`) |
| Vídeo | `<PSP>/VIDEO/` | `<nombre>.mp4` + `<nombre>.thm` |

### Al terminar la conversión

- **GBA:** copia `games/procesados/<carpeta>` a `<PSP>/PSP/GAME/<carpeta>`,
  añade la clave a `<PSP>/PSP5/moved.txt` y ejecuta `sync`. Así aparece
  directamente en **Juegos**.
- **PS1:** copia `games/procesados/<carpeta>` a `<PSP>/PSP/GAME/<carpeta>`.
  No toca `moved.txt`: los POPS ya se muestran en **Juegos**.
- **Vídeo:** copia `games/procesados/<nombre>.mp4` a `<PSP>/VIDEO/<nombre>.mp4`
  y la miniatura como `<nombre>.thm`. Conserva el nombre; si ya existe, lo
  reemplaza. No usa `M4Vxxxxx` ni `MP_ROOT`.

La copia usa `cp -rT` para los directorios: fusiona el contenido y no elimina
archivos que ya estén en el destino y no formen parte del paquete. Después hay
que reiniciar psp5 (o el PSP) para que lo detecte.

### Cargar después (sin reconvertir)

Si la PSP no estaba conectada o estaba suspendida, no hace falta volver a
convertir:

```bash
./psp_factory.sh --install gba "games/procesados/POKEMON EMERBPES"
./psp_factory.sh --install ps1 "games/procesados/SLUS00106"
./psp_factory.sh --install video "games/procesados/video_psp.mp4"
```

`--cargar` es un alias de `--install`. La ruta puede ser relativa a
`games/procesados/` (por ejemplo `--install gba "POKEMON EMERBPES"`). Para
vídeo, la miniatura se busca sola (`<nombre>.thm`); si no existe, copia solo el
MP4. El modo carga no usa Docker ni reconvierte nada.

### Montaje y espera

- En psp5: **△ → Power and USB → USB mode**; se sale con **○**.
- Si la consola está suspendida o no está en modo USB, el host no ve la stick.
  Despiértala y activa USB antes de cargar.
- Que aparezca en `lsusb` no basta: la partición debe estar montada. Comprueba
  con `lsblk -f` y monta la FAT32 de la PSP:

  ```bash
  udisksctl mount -b /dev/sdb1
  ```

  Ajusta `sdb1` al dispositivo real. El script solo detecta sticks ya montadas;
  si no aparece, revisa `findmnt` y usa `PSP_ROOT`.
- La detección busca `PSP/GAME` o los marcadores `MSTK_PRO.IND`/`MEMSTICK.IND`
  en `/media/$USER/disk`, `/media/$USER/*` y `/run/media/$USER/*`.
- `PSP_ROOT` fuerza la ruta:

  ```bash
  PSP_ROOT=/media/jhonayo/disk ./psp_factory.sh --install video "..."
  ```

- `PSP_MOUNT_WAIT=60` cambia la espera (30 s por defecto en terminal; `0` la
  desactiva). Con entrada no interactiva (tubería) no espera.

## Registro de conversiones

Cada ejecución añade líneas a `games/procesados/.log` (TSV con fecha y
mensaje). Sirve para saber qué se generó, con qué título y si se instaló:

```text
2026-10-22 12:34:56	inicio archivo=pokemon.gba tipo=gba
2026-10-22 12:35:10	carga tipo=gba origen=games/procesados/POKEMON EMERBPES destino=/media/jhonayo/disk/PSP/GAME/POKEMON EMERBPES
2026-10-22 12:35:10	gba archivo=pokemon.gba salida=games/procesados/POKEMON EMERBPES titulo=auto adaptado=si instalado=si
2026-10-22 12:36:02	ps1 archivo=juego.cue salida=games/procesados/SLUS00106 instalado=si
2026-10-22 12:37:20	carga tipo=video origen=games/procesados/video_psp.mp4 destino=/media/jhonayo/disk/VIDEO/video_psp.mp4
2026-10-22 12:37:20	video archivo=video.mp4 salida=games/procesados/video_psp.mp4 miniatura=games/procesados/video_psp.thm instalado=si
```

Las cargas (automáticas o con `--install`) añaden una línea
`carga tipo=... origen=... destino=...`. El archivo está dentro de `games/`,
así que no se versiona. No se rota automáticamente; si crece demasiado,
bórralo o vacíalo.

## Títulos personalizados

`tools/psp5_titles.json` permite fijar títulos por **carpeta** o por **código
de 4 caracteres** del juego:

```json
{
  "BPES": "Pokemon - Emerald",
  "POKEMON EMERBPES": "Pokemon Esmeralda",
  "Mi Juego GBA": "Mi Juego"
}
```

Prioridad del título:

1. `--title` o el prompt del script.
2. `tools/psp5_titles.json` (primero por carpeta, luego por código).
3. Cabecera del ROM (`0xA0`, 12 bytes).
4. Nombre de la carpeta sin los últimos 4 caracteres (el código), o el nombre
   completo si no hay código.

También puedes ejecutar el post-procesador a mano:

```bash
python3 tools/psp5_compat.py games/procesados/<carpeta> --title "Mi título"
```

Si no tienes Pillow en el host, ejecútalo dentro de la imagen:

```bash
docker run --rm \
  -v "$PWD/games:/app/games" \
  -v "$PWD:/app/factory:ro" \
  psp-factory python3 /app/factory/tools/psp5_compat.py \
  "/app/games/procesados/<carpeta>"
```

## Actualizar psp5

Actualizar psp5 es volver a copiar el `PSP` del zip nuevo (y
`ARK_LAUNCHER/VBOOT.PBP` si lo usas como launcher). **No se tocan** los juegos
de `PSP/GAME/<carpeta>`, `PSP5/covers` ni `PSP5/moved.txt`: los ajustes y las
carátulas se conservan.

Antes de actualizar, por si acaso, respalda:

- `PSP5/moved.txt`
- `PSP5/covers/`
- `PSP/GAME/PSP5/EBOOT.PBP`
- `PSP/SAVEDATA/ARK_01234/VBOOT.PBP`
- conserva `PSP/SAVEDATA/ARK_01234/VBOOT_ARKMENU.PBP`

Nuestros cambios en los juegos (títulos y arte dentro de `EBOOT`/`PBOOT`) y el
factory son independientes de la versión de psp5. Si una versión futura cambia
el formato de `moved.txt` o de las covers, habría que adaptar el factory; el
título y el arte incrustados seguirían funcionando. En el peor caso, vuelve a
pulsar □ y regenera las covers.

Tras actualizar, si las imágenes se ven mal: **△ → psp5 → Clear image cache**.

## Limpieza

Las salidas están en `games/procesados/`. El script las deja a nombre de tu
usuario, así que puedes borrarlas sin sudo:

```bash
rm -rf games/procesados/* games/procesados/.log   # todo lo procesado
rm -rf "games/procesados/<carpeta>"               # un juego concreto
```

No borres `games/` completo si quieres conservar los ROMs de entrada.

## Solución de problemas

- **`Unable to find image 'psp-factory'`**: la imagen no existe. Constrúyela
  con `docker build -t psp-factory .` (ver
  [Imagen Docker](#imagen-docker)). El script también la construye sola; si
  falla, revisa Docker y la red.
- **Error de permisos con Docker**: tu usuario debe poder usar Docker. Añádelo
  al grupo y vuelve a iniciar sesión:
  `sudo usermod -aG docker "$USER"`.
- **No hay archivos en `games/`**: el script crea `games/` y
  `games/procesados/` y termina. Copia los archivos a `games/` (no a
  `games/procesados/`) y vuelve a ejecutarlo.
- **El juego no aparece en psp5**: comprueba que esté en `PSP/GAME/<carpeta>/`
  con `EBOOT.PBP`, o en `ISO/` si es un ISO/CSO/ZSO. Los ISO solo pueden estar
  una subcarpeta dentro de `ISO/`.
- **Aparece en Apps y no en Juegos**: pulsa □ o añade la carpeta a
  `PSP5/moved.txt` y reinicia psp5.
- **Sale sin título o sin carátula**: borra `PSP5/cache` (incluye
  `cache/list.bin`) y reinicia psp5. Si usas covers propias, revisa que el
  nombre coincida con la carpeta; las covers de `PSP5/covers` tienen prioridad
  sobre el arte incrustado, así que si cambiaste el EBOOT y sigue saliendo la
  antigua, borra `PSP5/covers/<carpeta>.ico` y `.bg` (o usa Clear image cache
  para la caché).
- **El juego no arranca**: el post-procesador conserva `DATA.PSP` y `DATA.PSAR`,
  pero si algo falla, vuelve a generar el paquete desde el ROM o restaura el
  `EBOOT.PBP` original desde tu respaldo.
- **Archivos de `games/` propiedad de root**: el contenedor escribe como root,
  pero el script intenta devolverlos a tu usuario al terminar (y también al
  salir con error). Si no puede, ejecuta
  `sudo chown -R "$USER:$USER" games`.
- **No sé qué se generó**: revisa `games/procesados/.log`.
- **No detecta la PSP**: compruébala montada, que no esté suspendida y que
  exista `<PSP>/PSP/GAME` (o los marcadores `MSTK_PRO.IND`/`MEMSTICK.IND`), o
  define `PSP_ROOT`. En psp5, activa USB con △ → Power and USB. Si ya
  convertiste, usa `--install` para cargarlo después (ver
  [Carga en la PSP](#carga-en-la-psp)).

## Verificación y desarrollo

```bash
bash -n psp_factory.sh
python3 -m py_compile tools/psp5_compat.py
```

Prueba el post-procesador sobre una carpeta generada:

```bash
python3 tools/psp5_compat.py games/procesados/<carpeta>
python3 tools/psp5_compat.py games/procesados/<carpeta>   # idempotente
```

En la primera pasada el post-procesador imprime el título final y los tamaños
en bytes de las secciones que incrusta (`ICON0`, `PIC0`, `PIC1`); si lo vuelves
a ejecutar, indica que ya estaba adaptado. Puedes comprobar que `DATA.PSP` y
`DATA.PSAR` no cambian extrayendo ambas secciones del `EBOOT.PBP` original y del
adaptado y comparando sus hashes; el hash del `EBOOT.PBP` completo sí cambia,
porque se modifican `PARAM.SFO` y las imágenes.

## Ideas de mejora

Pendientes de valorar:

- **Modo lote**: procesar de una vez todos los archivos de `games/` en lugar de
  elegir uno por ejecución.
- **Comando de limpieza**: `./psp_factory.sh --clean` con confirmación, para no
  depender de `rm -rf`.
- **Comprobación de espacio libre** antes de convertir (sobre todo vídeo y PS1).
- **Detección de varios montajes de PSP**: si hay más de un candidato con
  `PSP/GAME`, preguntar cuál usar en vez de coger el primero.
- **Soporte de archivos comprimidos** (`.zip`, `.7z`) con un ROM dentro.

## Créditos

- [gba2psp](https://github.com/sahlberg/gba2psp) y
  [pop-fe](https://github.com/sahlberg/pop-fe), de sahlberg.
- TempGBA4PSP-Single-game, de GrabowskiDev.
- [psp5](https://github.com/08Weber/psp5), de Mille Weber.
- ARK-4 / ARK-5.
