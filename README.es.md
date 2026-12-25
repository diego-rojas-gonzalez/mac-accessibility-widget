<div align="center">

<img src="gifs/es/1-de-los-dos-lados.gif" width="760" alt="El mismo gesto mueve el cursor igual con el USB hacia el fondo o hacia ti">

# Mac Accessibility Widget

**Usa tu Magic Trackpad de los dos lados.**

macOS 14+ · Apple Silicon · Español e inglés

[English](README.md) · **Español**

</div>

Si giras un Magic Trackpad 180°, con el puerto USB hacia ti, macOS mueve todo al revés. Esta app lo corrige: con un clic le dices de qué lado lo tienes y el cursor vuelve a seguir a tu dedo.

<img src="gifs/es/2-sin-la-app.gif" width="640" alt="Sin la app, el cursor va al lado contrario del dedo">

## Qué hace

### Cambia de lado con un clic

Haz clic en el dibujo del trackpad para pasar de *Invertido* (USB hacia ti) a *Normal*. Solo cambia el Magic Trackpad externo: el trackpad integrado y los ratones siguen igual.

<img src="gifs/es/3-girar.gif" width="640" alt="Un clic en el dibujo gira el trackpad entre Normal e Invertido">

### Mover y arrastrar

La ventana muestra tus dedos y hacia dónde te mueves, y comprueba que el cursor de verdad te siga.

<img src="gifs/es/4-mover-y-arrastrar.gif" width="640" alt="Un dedo mueve el cursor y arrastra una ventana">

### Scroll

<img src="gifs/es/5-scroll.gif" width="640" alt="Dos dedos desplazan una página hacia arriba y hacia abajo">

### Gestos de 3 y 4 dedos

Mission Control, Exposé y el cambio de escritorio responden hacia donde deslizas.

<img src="gifs/es/6-gestos.gif" width="640" alt="Tres dedos abren Mission Control, cambian de escritorio y abren Exposé">

### Ordena tus monitores

Arrástralos en el mapa o pulsa el botón para recorrer los formatos. Tu orden se conserva como *Default* mientras la app esté abierta.

<img src="gifs/es/7-monitores.gif" width="640" alt="Los monitores se ordenan con el botón de formatos y arrastrándolos">

<sub>Los GIF son animaciones ilustradas. [Ver el recorrido completo](gifs/es/0-completo.gif) (4,6 MB).</sub>

## Instalar

Necesitas macOS 14 o posterior, un Mac con Apple Silicon y las herramientas de línea de comandos de Xcode (`xcode-select --install`).

1. Descarga y compila:

   ```bash
   git clone https://github.com/diego-rojas-gonzalez/mac-accessibility-widget.git
   cd mac-accessibility-widget
   ./build.sh && ./visual/build.sh && open TrackpadInverter.app
   ```

2. Activa `TrackpadInverter.app` en Ajustes del Sistema > Privacidad y seguridad > **Accesibilidad**. El icono de la barra se ve atenuado hasta que tiene el permiso.
3. Haz clic en el icono de la barra para abrir la ventana. Con clic derecho puedes salir.

> [!NOTE]
> Cada vez que recompiles TrackpadInverter, quítala de Accesibilidad con «−» y vuelve a agregarla: macOS la trata como una app nueva. Recompilar solo la ventana no afecta al permiso.

## Qué invierte

| | Invertido | Normal |
|---|---|---|
| Mover y arrastrar | Los dos ejes | Como en macOS |
| Scroll | Solo arriba y abajo | Como en macOS |
| Gestos de 3 y 4 dedos | Los dos ejes | Como en macOS |

## Idioma

Las apps siguen el idioma de macOS. Para elegir otro en una sola app, agrégala en Ajustes del Sistema > General > Idioma y región > **Aplicaciones** y vuelve a abrirla.

## Privacidad

El permiso de Accesibilidad sirve para corregir los movimientos del puntero. La app no escucha el teclado y el código no hace conexiones de red. Solo guarda en tu Mac si usas Normal o Invertido y una línea con contadores de diagnóstico.

## Limitaciones

- Usa funciones de macOS no documentadas por Apple para reconocer el trackpad, leer los dedos e invertir los gestos. Una actualización del sistema podría romperlas.
- En movimientos largos y rápidos puede verse un segundo cursor. `diagnostics/record.c` sirve para investigarlo.
- No se abre sola al iniciar sesión.

## Colaborar

Los issues y pull requests son bienvenidos. Ayuda mucho saber cómo funciona en otras versiones de macOS y otros modelos de Magic Trackpad.

| Ruta | Qué es |
|---|---|
| `main.m` | **TrackpadInverter**, la app de la barra que invierte los movimientos |
| `visual/main.swift` | **Mac Accessibility Widget**, la ventana |
| `es.lproj`, `visual/es.lproj` | Traducciones al español; el inglés está en el código |
| `diagnostics/record.c` | Grabador de la posición del cursor |

Antes de enviar un cambio, compila las dos apps y corre sus pruebas. La primera necesita un Magic Trackpad conectado:

```bash
./TrackpadInverter.app/Contents/MacOS/TrackpadInverter --test
```

```bash
mkdir -p /tmp/snapshots && ./visual/TrackpadVisual.app/Contents/MacOS/TrackpadVisual --snapshot /tmp/snapshots
```

Para agregar un idioma, copia las dos carpetas `es.lproj`, tradúcelas y añade el nuevo a la línea `cp` y a `CFBundleLocalizations` en cada `build.sh`.
