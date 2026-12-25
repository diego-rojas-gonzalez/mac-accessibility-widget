# Mac Accessibility Widget

Usa el Magic Trackpad girado 180° en macOS, con el puerto USB hacia ti y el lado delgado hacia el fondo.

Son dos apps pequeñas:

- **TrackpadInvertido**: vive en la barra de menús e invierte el cursor y los gestos de 3 y 4 dedos, solo para el Magic Trackpad externo. El trackpad integrado y los ratones no cambian.
- **Mac Accessibility Widget**: dibuja el trackpad en semi-3D, muestra con flechas hacia dónde te mueves y comprueba que el cursor siga a tu dedo. También ordena los monitores. Se abre con un clic en el icono de la barra.

## Instalar

Necesita macOS 14 o posterior, un Mac con Apple Silicon y las herramientas de línea de comandos de Xcode (`xcode-select --install`).

```bash
./build.sh && ./visual/build.sh && open TrackpadInvertido.app
```

Después agrega `TrackpadInvertido.app` en Ajustes del Sistema > Privacidad y seguridad > **Accesibilidad**. El icono de la barra se ve atenuado hasta que tiene el permiso. Mac Accessibility Widget no lo necesita.

> Cada vez que recompiles TrackpadInvertido, quítala de Accesibilidad con «−» y vuelve a agregarla. macOS la trata como una app nueva. Recompilar solo Mac Accessibility Widget no afecta al permiso.

## Uso

- **Clic en el icono de la barra:** abre Mac Accessibility Widget. **Clic derecho:** menú con «Salir».
- **Clic en el dibujo del trackpad:** cambia entre *Invertido* (USB hacia ti) y *Normal*.
- **Monitores:** arrástralos en el mapa, o pulsa el botón de la derecha para recorrer los formatos. Tu orden se conserva como *Default* mientras la app esté abierta.

## Configuración

Hay una sola, y se aplica únicamente al Magic Trackpad:

| | Invertido | Normal |
|---|---|---|
| Mover y arrastrar | Los dos ejes | Como en macOS |
| Scroll | Solo arriba y abajo | Como en macOS |
| Gestos de 3 y 4 dedos | Los dos ejes | Como en macOS |

## Limitaciones

- Usa funciones de macOS no documentadas por Apple para reconocer el trackpad, leer los dedos e invertir los gestos. Una actualización del sistema podría romperlas.
- En movimientos largos y rápidos puede verse un segundo cursor. `diagnostico/registrar.c` sirve para investigarlo.
- No se abre sola al iniciar sesión.

## Pruebas

```bash
./TrackpadInvertido.app/Contents/MacOS/TrackpadInvertido --test
```
