import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zalet/services/claude_service.dart';
import 'package:zalet/services/process_runner.dart';

import 'fakes.dart';

const schema = {'type': 'object'};

ProcessOutput cliError(String result, {Object? status}) => out(jsonEncode({
      'type': 'result',
      'subtype': 'success',
      'is_error': true,
      'result': result,
      'api_error_status': status,
    }), code: 1);

void main() {
  late FakeRunner runner;
  late ClaudeService claude;
  late List<ProcessOutput> replies;

  setUp(() {
    replies = [];
    runner = FakeRunner((_, _, _) => replies.removeAt(0));
    claude = ClaudeService(
      runner,
      executable: 'claude.exe',
      workDir: 'D:/tmp/zalet-claude',
      environment: {
        'PATH': 'C:/bin',
        'USERPROFILE': 'C:/Users/me',
        'ANTHROPIC_API_KEY': 'sk-secret',
        'anthropic_auth_token': 'x',
      },
      retryDelay: Duration.zero,
    );
  });

  test('prompt goes through stdin, tools off, API keys removed', () async {
    replies.add(claudeOut({'answer': 'ок'}));
    final reply = await claude.ask('Привіт', schema);
    expect(reply.data, {'answer': 'ок'});
    expect(reply.model, 'claude-sonnet-5-5');
    expect(runner.lastStdin, 'Привіт');
    final args = runner.calls.single.skip(1).toList();
    expect(args, containsAllInOrder(['-p', '--output-format', 'json']));
    expect(args[args.indexOf('--tools') + 1], '');
    expect(jsonDecode(args[args.indexOf('--json-schema') + 1]), schema);
    expect(runner.lastIncludeParent, isFalse);
    expect(runner.lastEnvironment!.keys, unorderedEquals(['PATH', 'USERPROFILE']));
    expect(runner.lastWorkingDirectory, 'D:/tmp/zalet-claude');
  });

  test('falls back to JSON inside the text result', () async {
    replies.add(out(jsonEncode({
      'subtype': 'success',
      'is_error': false,
      'result': 'Ось план:\n```json\n{"segments": []}\n```',
    })));
    expect((await claude.ask('x', schema)).data, {'segments': []});
  });

  test('usage limit: clear message with reset time, no retries', () async {
    replies.add(cliError("You've hit your limit · resets 3pm (Europe/Kyiv)"));
    await expectLater(
      claude.ask('x', schema),
      throwsA(isA<ClaudeLimitException>()
          .having((e) => e.resetsAt, 'resetsAt', '3pm (Europe/Kyiv)')
          .having((e) => e.message, 'message', contains('Ліміт Claude Pro вичерпано'))),
    );
    expect(runner.calls, hasLength(1));
  });

  test('429 status is a limit too', () async {
    replies.add(cliError('API Error: 429', status: 429));
    await expectLater(claude.ask('x', schema), throwsA(isA<ClaudeLimitException>()));
  });

  test('not logged in tells how to log in', () async {
    replies.add(out('', code: 1, stderr: 'Invalid API key · Please run /login'));
    await expectLater(
      claude.ask('x', schema),
      throwsA(isA<ClaudeException>().having((e) => e.message, 'message', contains('/login'))),
    );
    expect(runner.calls, hasLength(1));
  });

  test('transient failures are retried, then succeed', () async {
    replies
      ..add(cliError('API Error: Overloaded', status: 529))
      ..add(out('garbage', code: 1))
      ..add(claudeOut({'ok': true}));
    expect((await claude.ask('x', schema)).data, {'ok': true});
    expect(runner.calls, hasLength(3));
  });

  test('gives up after the last attempt', () async {
    replies.addAll(List.generate(3, (_) => cliError('API Error: Overloaded', status: 529)));
    await expectLater(claude.ask('x', schema), throwsA(isA<ClaudeException>()));
    expect(runner.calls, hasLength(3));
  });
}
