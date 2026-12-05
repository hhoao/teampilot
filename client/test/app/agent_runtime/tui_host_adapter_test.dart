import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/tui_host_adapter.dart';
import 'package:teampilot/services/terminal/terminal_export.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/terminal_transport.dart';

import '../../support/flush_terminal_engine.dart';
import '../../support/in_memory_filesystem.dart';
import '../../support/rust_lib_test_init.dart';

void main() {
  setUpAll(initRustLibForTests);

  late _FakeTransport transport;
  late TerminalSession session;
  late TerminalSessionByteChannel channel;

  setUp(() {
    transport = _FakeTransport();
    session = TerminalSession(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executable: '/bin/sh',
      fs: InMemoryFilesystem(),
      validateLaunch: false,
      parseExecutable: false,
      confirmFallback: const Duration(milliseconds: 1),
      transportStarter:
          (
            executable, {
            required arguments,
            required workingDirectory,
            required columns,
            required rows,
            environment,
          }) => Future.value(transport),
    );
    channel = TerminalSessionByteChannel(session);
  });

  tearDown(() async {
    await channel.close();
    session.dispose();
    await transport.outputController.close();
  });

  Future<void> connect({
    void Function(String)? onEveryUserLineSubmitted,
  }) async {
    final started = Completer<void>();
    session.connect(
      workingDirectory: Directory.systemTemp.path,
      onProcessStarted: started.complete,
      onEveryUserLineSubmitted: onEveryUserLineSubmitted,
    );
    await started.future;
  }

  test('package output feeds the terminal engine exactly once', () async {
    final surface = TerminalEngineTuiSurface(session.engine);
    final subscription = channel.input.listen((bytes) async {
      surface.feed(bytes);
      await surface.sync();
    });
    addTearDown(subscription.cancel);
    await connect();

    transport.outputController.add(Uint8List.fromList(utf8.encode('once\r\n')));
    await Future<void>.delayed(Duration.zero);
    await flushTerminalEngine(session.engine);

    final text = exportTerminalScrollback(session.engine);
    expect(RegExp('once').allMatches(text), hasLength(1));
    expect(surface.grid.rows, 24);
    expect(surface.grid.columns, 80);
  });

  test('package output emitted before driver attach is retained', () async {
    await connect();
    transport.outputController.add(
      Uint8List.fromList(utf8.encode('early\r\n')),
    );
    await Future<void>.delayed(Duration.zero);

    final received = <String>[];
    final subscription = channel.input.listen(
      (bytes) => received.add(utf8.decode(bytes)),
    );
    addTearDown(subscription.cancel);
    await Future<void>.delayed(Duration.zero);

    expect(received, ['early\r\n']);
  });

  test('writes preserve terminal observation and reach the PTY', () async {
    final submitted = <String>[];
    await connect(onEveryUserLineSubmitted: submitted.add);

    channel.write(Uint8List.fromList(utf8.encode('hello\r')));
    await Future<void>.delayed(Duration.zero);

    expect(submitted, ['hello']);
    expect(transport.writes, hasLength(1));
    expect(utf8.decode(transport.writes.single), 'hello\r');
  });

  test('surface maps grid cells and waits for paint or timeout', () async {
    await connect();
    final surface = TerminalEngineTuiSurface(session.engine);
    session.onViewportResize(40, 5);
    final painted = surface.painted(timeout: const Duration(seconds: 1));

    surface.feed(utf8.encode('grid'));
    await painted.timeout(const Duration(seconds: 2));
    await surface.sync().timeout(const Duration(seconds: 2));

    expect(surface.grid.rows, 5);
    expect(surface.grid.columns, 40);
    expect(surface.grid.codepointAt(0, 0), 'g'.codeUnitAt(0));
    expect(surface.grid.flagsAt(0, 0), session.engine.grid.flagsAt(0, 0));
    await surface.painted(timeout: const Duration(milliseconds: 1));
  });

  test('process exit propagates through the byte channel', () async {
    await connect();
    final exit = channel.exitCode;

    transport.doneCompleter.complete(9);
    await Future<void>.delayed(Duration.zero);

    expect(await exit, 9);
  });

  test('input close and channel detach are idempotent', () async {
    await connect();
    await channel.closeInput();
    await channel.closeInput();
    expect(channel.inputCloseCalls, 1);
    expect(
      () => channel.write(Uint8List.fromList(utf8.encode('x'))),
      throwsStateError,
    );

    await channel.close();
    await channel.close();

    expect(channel.closeCalls, 1);
    expect(session.isConnected, isTrue);
    expect(transport.closed, isFalse);
  });

  test(
    'closing a stale channel does not disable the current package feed',
    () async {
      await connect();
      final current = TerminalSessionByteChannel(session);
      final surface = TerminalEngineTuiSurface(session.engine);
      final subscription = current.input.listen(surface.feed);
      addTearDown(subscription.cancel);
      addTearDown(current.close);

      await channel.close();
      transport.outputController.add(
        Uint8List.fromList(utf8.encode('current\r\n')),
      );
      await Future<void>.delayed(Duration.zero);
      await flushTerminalEngine(session.engine);

      expect(exportTerminalScrollback(session.engine), contains('current'));
    },
  );

  test(
    'disconnect and detach restore engine feed for a reclaimed shell',
    () async {
      await connect();
      final previousOutput = transport.outputController;
      session.disconnect();
      await channel.close();
      expect(session.isConnected, isFalse);

      transport = _FakeTransport();
      addTearDown(previousOutput.close);
      await connect();
      transport.outputController.add(
        Uint8List.fromList(utf8.encode('reclaimed\r\n')),
      );
      await Future<void>.delayed(Duration.zero);
      await flushTerminalEngine(session.engine);

      expect(exportTerminalScrollback(session.engine), contains('reclaimed'));
    },
  );
}

final class _FakeTransport implements TerminalTransport {
  final outputController = StreamController<Uint8List>();
  final doneCompleter = Completer<int>();
  final writes = <Uint8List>[];
  bool closed = false;

  @override
  Stream<Uint8List> get output => outputController.stream;

  @override
  Future<int> get done => doneCompleter.future;

  @override
  int? get pid => null;

  @override
  void close() {
    if (closed) return;
    closed = true;
    if (!doneCompleter.isCompleted) doneCompleter.complete(0);
  }

  @override
  void resize(int rows, int columns) {}

  @override
  void write(Uint8List data) => writes.add(data);
}
