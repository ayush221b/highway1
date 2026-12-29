@Tags(['route'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/clear_route.dart' as audit;

void main() {
  final dir = Platform.environment['ROUTE'] ?? 'route_data';
  test(
    'all 1,248 tiles have clear lanes and matching solid street props',
    audit.main,
    timeout: const Timeout(Duration(minutes: 12)),
    skip: File('$dir/towns.json').existsSync() ? false : 'needs town tiles',
  );
}
