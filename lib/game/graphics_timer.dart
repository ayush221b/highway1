import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_scene/gpu.dart' show nativeGraphicsContext;
import 'package:web/web.dart' as web;

/// The graphics context the game draws with, once there is one.
web.WebGL2RenderingContext? get _context {
  final gl = nativeGraphicsContext;
  return gl == null ? null : gl as web.WebGL2RenderingContext;
}

/// The graphics chip's name, where the browser gives it.
String? graphicsCard() {
  try {
    final gl =
        _context ??
        web.HTMLCanvasElement().getContext('webgl2')
            as web.WebGL2RenderingContext?;
    if (gl == null) return null;
    final info = gl.getExtension('WEBGL_debug_renderer_info');
    // Firefox gives the name without the extension.
    final name = gl.getParameter(info == null ? 0x1F01 : 0x9246);
    return (name as JSString?)?.toDart;
  } catch (_) {
    return null;
  }
}

/// Waits until the graphics chip has finished everything it was given, and
/// says how long that took, in milliseconds. The browser's own timer counts
/// overlapping work twice on a Mac, and most browsers have none.
///
/// It holds up the page, so it is for measuring only.
double waitForGraphics() {
  final gl = _context;
  if (gl == null) return 0;
  const reading = web.WebGL2RenderingContext.READ_FRAMEBUFFER,
      packing = web.WebGL2RenderingContext.PIXEL_PACK_BUFFER;
  final watch = Stopwatch()..start();
  final frame = gl.getParameter(
    web.WebGL2RenderingContext.READ_FRAMEBUFFER_BINDING,
  );
  final buffer = gl.getParameter(
    web.WebGL2RenderingContext.PIXEL_PACK_BUFFER_BINDING,
  );
  gl
    ..bindBuffer(packing, null)
    ..bindFramebuffer(reading, null)
    ..readPixels(
      0,
      0,
      1,
      1,
      web.WebGL2RenderingContext.RGBA,
      web.WebGL2RenderingContext.UNSIGNED_BYTE,
      Uint8List(4).toJS,
    )
    ..bindFramebuffer(reading, frame as web.WebGLFramebuffer?)
    ..bindBuffer(packing, buffer as web.WebGLBuffer?);
  return watch.elapsedMicroseconds / 1000;
}
