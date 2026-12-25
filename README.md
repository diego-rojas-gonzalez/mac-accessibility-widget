# Better Magic Trackpad Orientation (MyTrackpad)

Usa el Magic Trackpad girado 180° en macOS, con el puerto USB hacia ti y el lado delgado hacia el fondo.

Son dos apps pequeñas:

- **TrackpadInvertido**: vive en la barra de menús e invierte el cursor y los gestos de 3 y 4 dedos, solo para el Magic Trackpad externo. El trackpad integrado y los ratones no cambian.
- **Trackpad Visual**: dibuja el trackpad en semi-3D, muestra con flechas hacia dónde te mueves y comprueba que el cursor siga a tu dedo. Se abre desde el menú, en **Ver indicador visual**.

## Instalar

Necesita macOS 14 o posterior, un Mac con Apple Silicon y las herramientas de línea de comandos de Xcode (`xcode-select --install`).

```bash
./build.sh && ./visual/build.sh && open TrackpadInvertido.app
```

Después agrega `TrackpadInvertido.app` en Ajustes del Sistema > Privacidad y seguridad > **Accesibilidad**. El icono de la barra se ve atenuado hasta que tiene el permiso. Trackpad Visual no lo necesita.

> Cada vez que recompiles TrackpadInvertido, quítala de Accesibilidad con «−» y vuelve a agregarla. macOS la trata como una app nueva. Recompilar solo Trackpad Visual no afecta al permiso.

## Configuración

| Opción | Valor por defecto |
|---|---|
| Cursor | Invertido en horizontal y vertical |
| Gestos de 3 y 4 dedos | Invertidos |
| Scroll | Sin invertir |

Con el trackpad girado, el scroll sin invertir se siente natural si **Desplazamiento natural** está desactivado en macOS. Se puede cambiar en Trackpad Visual.

## Limitaciones

- Usa funciones de macOS no documentadas por Apple para reconocer el trackpad, leer los dedos e invertir los gestos. Una actualización del sistema podría romperlas.
- Puede verse un leve parpadeo del cursor al moverlo rápido.
- No se abre sola al iniciar sesión.

## Pruebas

```bash
./TrackpadInvertido.app/Contents/MacOS/TrackpadInvertido --test
```
