import 'dart:isolate';

Future<T> runVdfComputation<T>(T Function() computation) =>
    Isolate.run(computation);
