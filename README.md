# VideoM4

VideoM4 es una aplicación SwiftUI para macOS con Apple Silicon. Permite elegir un límite de resolución de hasta 2160p (4K), si la fuente lo ofrece, o guardar solo el audio en M4A. Trabaja con un video por enlace.

## Calidad de salida

En modo video, VideoM4 conserva las pistas disponibles y las une en un contenedor MP4 o MKV cuando corresponde, sin volver a codificar el video. Eso preserva la calidad del flujo disponible en origen: no recupera detalle que la plataforma ya haya descartado. En modo audio se prefiere AAC/M4A y puede haber conversión si la fuente no ofrece una pista compatible.

## Construir en tu Mac

1. Descarga o clona el código y abre la carpeta del proyecto.
2. En un Mac con Apple Silicon y macOS 13 o posterior, instala las herramientas de desarrollo de Apple si no las tienes: `xcode-select --install`.
3. Abre `Construir_VideoM4.command` o ejecuta `bash ./Construir_VideoM4.command` en Terminal. El constructor necesita internet para descargar y comprobar las dependencias.
4. Una vez terminada la construcción, puedes mover `VideoM4.app` a **Aplicaciones**. El paquete incorpora sus dependencias y no las instala globalmente.

Este repositorio contiene el kit de construcción, no una aplicación precompilada. El paquete se firma localmente; no está notarizado por Apple. La compilación y la prueba de descarga en un Mac real siguen pendientes de verificación para esta publicación.

## Dependencias y uso responsable

El kit no incluye los binarios de yt-dlp, Deno, FFmpeg o FFprobe. Consulta [origen y licencias de los componentes](LICENCIAS_Y_FUENTES.txt) antes de redistribuir una copia compilada.

Usa el proyecto solo donde la plataforma, los titulares de derechos y la legislación aplicable permitan la descarga. Consulta los [Términos de YouTube](https://www.youtube.com/t/terms?hl=es-419). VideoM4 no está afiliado a YouTube ni a Google. No se incluyen videos ni muestras de terceros.
