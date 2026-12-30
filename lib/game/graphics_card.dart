/// How much picture a graphics chip can be expected to draw, before anything
/// has been measured.
enum CardClass { slow, middling, fast }

/// Reads the class off the name the browser gives, such as
/// `ANGLE (Apple, ANGLE Metal Renderer: Apple M1, Unspecified Version)`.
/// Browsers that hide the name, or round it to "or similar", say nothing
/// about the machine: those count as middling.
CardClass cardClass(String? name) {
  final n = (name ?? '').toLowerCase();
  bool has(String pattern) => RegExp(pattern).hasMatch(n);
  // Drawn by the processor, without a graphics chip.
  if (has('swiftshader|llvmpipe|basic render|software')) return CardClass.slow;
  if (n.isEmpty || has('or similar')) return CardClass.middling;
  if (RegExp(r'apple m(\d+)( pro| max| ultra)?').firstMatch(n) case final m?) {
    final year = int.parse(m[1]!);
    if (m[2] != null) {
      return m[2] == ' pro' && year < 3 ? CardClass.middling : CardClass.fast;
    }
    return year < 3 ? CardClass.slow : CardClass.middling;
  }
  if (has(r'\brtx\b|quadro rtx')) return CardClass.fast;
  if (RegExp(r'gtx (\d+)').firstMatch(n) case final m?) {
    final model = int.parse(m[1]!);
    return model % 100 >= 60 && model >= 1060
        ? CardClass.fast
        : model >= 960
        ? CardClass.middling
        : CardClass.slow;
  }
  if (has(r'geforce|quadro|nvidia')) return CardClass.middling;
  if (RegExp(r'radeon(?:\(tm\))? rx (\d+)').firstMatch(n) case final m?) {
    return int.parse(m[1]!) >= 5600 ? CardClass.fast : CardClass.middling;
  }
  if (has(r'radeon(\(tm\))? pro|intel.*arc')) return CardClass.middling;
  // Chips that share the processor's memory, and phones.
  if (has('intel|radeon|vega|adreno|mali|powervr|videocore')) {
    return CardClass.slow;
  }
  return CardClass.middling;
}

/// The chip's name without the browser's wrapping, for people to read.
String cardName(String? name) {
  final n = name?.trim() ?? '';
  if (n.isEmpty) return 'not given by the browser';
  final inner =
      RegExp(r'^ANGLE \([^,]+, (.+)\)$').firstMatch(n)?[1] ??
      RegExp(r'^ANGLE \((.+)\)$').firstMatch(n)?[1] ??
      n;
  return inner
      .replaceFirst('ANGLE Metal Renderer: ', '')
      .replaceFirst(RegExp(', Unspecified Version.*'), '')
      .replaceFirst(RegExp(r' \(0x[0-9A-Fa-f]+\)'), '')
      .replaceFirst(RegExp(r' Direct3D.*'), '')
      .trim();
}
