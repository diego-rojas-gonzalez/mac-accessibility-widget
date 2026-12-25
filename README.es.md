<div align="center">

<img src="gifs/es.gif" width="800" alt="Recorrido por la app en siete partes: el trackpad funciona de los dos lados, el problema sin la app, cambiar de lado con un clic, mover y arrastrar, scroll, gestos y ordenar los monitores">

# Mac Accessibility Widget

**Usa tu Magic Trackpad de los dos lados.**

macOS 14+ · Apple Silicon · Español e inglés

[English](README.md) · **Español**

</div>

Si giras un Magic Trackpad 180°, con el puerto USB hacia ti, macOS mueve todo al revés. Esta app lo corrige: con un clic le dices de qué lado lo tienes y el cursor vuelve a seguir a tu dedo.

## Qué hace

- **Cambia de lado con un clic.** Haz clic en el dibujo del trackpad para pasar de *Invertido* (USB hacia ti) a *Normal*. Solo cambia el Magic Trackpad externo: el trackpad integrado y los ratones siguen igual.
- **Todo sigue a tus dedos.** Mover, arrastrar, hacer scroll y los gestos de 3 y 4 dedos: Mission Control, Exposé y el cambio de escritorio.
- **Comprueba que funciona.** La ventana muestra tus dedos y hacia dónde te mueves, y verifica que el cursor de verdad te siga.
- **Ordena tus monitores.** Arrástralos en el mapa o pulsa el botón para recorrer los formatos. Tu orden se conserva como *Default* mientras la app esté abierta.
- **Solo lo que necesitas.** Haz clic en el título de una sección para plegarla: la ventana recuerda cómo la dejaste. La sección del trackpad solo aparece mientras hay un Magic Trackpad conectado.

## Instalar

Necesitas macOS 14 o posterior, un Mac con Apple Silicon y las herramientas de línea de comandos de Xcode (`xcode-select --install`).

```bash
git clone https://github.com/diego-rojas-gonzalez/mac-accessibility-widget.git
cd mac-accessibility-widget
./install.sh
```

Compila la app, la deja en `~/Applications`, la abre y agrega el comando `trackpad` en `~/.local/bin`. No pide contraseña de administrador. Para actualizar, vuelve a ejecutarlo.

Haz clic en el icono de la barra para abrir la ventana. Con clic derecho puedes salir.

### El comando `trackpad`

| Comando | Qué hace |
|---|---|
| `trackpad on` | Invierte el trackpad (USB hacia ti) |
| `trackpad off` | Vuelve a normal (USB hacia el fondo) |
| `trackpad status` | Muestra el modo, el trackpad y el permiso |
| `trackpad setup` | Revisa el permiso y lo pide solo si tu trackpad lo necesita |
| `trackpad login on` / `off` | Abre la app al iniciar sesión, o no |
| `trackpad uninstall` | Devuelve el trackpad a normal y quita la app, sus ajustes y su permiso |

> [!NOTE]
> El Magic Trackpad con USB-C no necesita ningún permiso. Si un modelo no puede girar su propia superficie tras varios intentos, la app necesita el de **Accesibilidad**, y el icono de la barra se ve atenuado hasta que lo tiene. Solo puedes darlo tú: `trackpad setup` abre el lugar exacto en Ajustes del Sistema. Repítelo después de cada actualización.

## Cómo funciona

La app le pide al Magic Trackpad que gire su propia superficie 180°. El trackpad entrega entonces cada toque ya girado, así que el cursor va hacia el lado correcto desde el principio, sin saltos. Al salir de la app, el trackpad vuelve a la normalidad.

Si un modelo no lo admite, la app corrige cada movimiento después de que macOS lo hace. También funciona, pero en trazos largos y rápidos puede verse un segundo cursor, y el scroll hacia los lados no se invierte.

## Qué invierte

| | Invertido | Normal |
|---|---|---|
| Mover y arrastrar | Los dos ejes | Como en macOS |
| Scroll | Los dos ejes | Como en macOS |
| Gestos de 3 y 4 dedos | Los dos ejes | Como en macOS |

## Idioma

Las apps se abren en inglés. Para usarlas en español, elige **Español** arriba a la derecha en la ventana. La ventana cambia al instante, el icono de la barra de menús también, y la elección se guarda.

## Privacidad

La app no escucha el teclado y el código no hace conexiones de red. Solo guarda en tu Mac si usas Normal o Invertido, el idioma, qué secciones están plegadas y unas pocas líneas de diagnóstico.

## Limitaciones

- Usa funciones de macOS no documentadas por Apple para reconocer el trackpad, leer los dedos y girar su superficie. Una actualización del sistema podría romperlas.
- Solo se ha probado con el Magic Trackpad USB-C por Bluetooth.
- No se abre al iniciar sesión, salvo que ejecutes `trackpad login on`.

## Colaborar

Los issues y pull requests son bienvenidos. Ayuda mucho saber cómo funciona en otras versiones de macOS y otros modelos de Magic Trackpad.

| Ruta | Qué es |
|---|---|
| `main.m` | **TrackpadInverter**, la app de la barra que invierte los movimientos |
| `command.m` | El comando `trackpad` |
| `install.sh` | Compila e instala todo |
| `visual/main.swift` | **Mac Accessibility Widget**, la ventana |
| `es.lproj`, `visual/es.lproj` | Traducciones al español; el inglés está en el código |
| `diagnostics/record.c` | Grabador de la posición del cursor, para buscar saltos |

Antes de enviar un cambio, compila las dos apps (`./build.sh && ./visual/build.sh`) y corre sus pruebas. La primera necesita un Magic Trackpad conectado:

```bash
./TrackpadInverter.app/Contents/MacOS/TrackpadInverter --test
```

```bash
mkdir -p /tmp/snapshots && "./visual/Mac Accessibility Widget.app/Contents/MacOS/TrackpadVisual" --snapshot /tmp/snapshots
```

Para agregar un idioma, copia las dos carpetas `es.lproj`, tradúcelas, añade el nuevo a la línea `cp` y a `CFBundleLocalizations` en cada `build.sh`, y agrégalo a `Language` en `visual/main.swift`.
