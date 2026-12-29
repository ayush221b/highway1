import 'package:flutter_test/flutter_test.dart';
import 'package:highway1/world/work_queue.dart';

Iterable<void> broken() sync* {
  yield null;
  throw StateError('bad terrain');
}

void main() {
  test('a failed urgent step cannot stop the queue', () {
    final queue = WorkQueue();
    final calls = <String>[];
    Iterable<void> good(String name) sync* {
      calls.add(name);
    }

    queue
      ..add(good('normal'))
      ..add(broken(), urgent: true)
      ..add(good('urgent'), urgent: true)
      ..run(100);
    expect(calls, ['urgent', 'normal']);
    expect(queue.length, 0);
  });

  test('a waiting loader is notified of failure and completion', () async {
    final queue = WorkQueue();
    final failed = expectLater(queue.finish(broken()), throwsStateError);
    final next = queue.finish(const []);
    queue.run(100);
    await failed;
    await next;
    expect(queue.length, 0);
  });

  test('dropped sections do no work before or after a yield', () {
    final queue = WorkQueue();
    var calls = 0;
    Iterable<void> build() sync* {
      calls++;
      yield null;
      calls++;
    }

    queue
      ..add(build(), keep: () => false)
      ..add(build(), keep: () => calls == 0)
      ..run(100);
    expect(calls, 1);
    expect(queue.length, 0);
  });
}
