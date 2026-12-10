import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'process_runner.dart';

/// Помилка Claude з поясненням для людини.
class ClaudeException implements Exception {
  const ClaudeException(this.message, {this.retryable = false});

  final String message;

  /// Чи має сенс спробувати ще раз автоматично (збій мережі, тайм-аут).
  final bool retryable;

  @override
  String toString() => message;
}

/// Ліміт підписки Claude Pro вичерпано. Повторювати зараз марно.
class ClaudeLimitException extends ClaudeException {
  const ClaudeLimitException(super.message, {this.resetsAt});

  /// Коли ліміт оновиться, як пише Claude (наприклад, «3pm (Europe/Kyiv)»).
  final String? resetsAt;
}

/// Відповідь Claude: JSON, уже перевірений за схемою самим CLI.
class ClaudeReply {
  const ClaudeReply(this.data, {this.model});

  final Map<String, Object?> data;
  final String? model;
}

/// Claude тільки через локальний `claude -p` під підпискою Pro.
///
/// - Промпт іде через stdin (без обмежень довжини командного рядка).
/// - Усі інструменти Claude вимкнені: він лише відповідає текстом.
/// - API-ключі прибираються з оточення, щоб оплата не пішла з API.
/// - Запуск у порожній робочій папці: жодні CLAUDE.md туди не потрапляють.
class ClaudeService {
  ClaudeService(
    this._runner, {
    required this.executable,
    required this.workDir,
    Map<String, String>? environment,
    this.timeout = const Duration(minutes: 4),
    this.attempts = 3,
    this.retryDelay = const Duration(seconds: 3),
  }) : _environment = environment ?? Platform.environment;

  final ProcessRunner _runner;
  final String executable;
  final String workDir;
  final Map<String, String> _environment;
  final Duration timeout;
  final int attempts;
  final Duration retryDelay;

  /// Змінні, через які CLI міг би піти в платний API замість підписки.
  static const blockedEnv = {
    'ANTHROPIC_API_KEY',
    'ANTHROPIC_AUTH_TOKEN',
    'ANTHROPIC_BASE_URL',
    'CLAUDE_CODE_USE_BEDROCK',
    'CLAUDE_CODE_USE_VERTEX',
    'CLAUDE_CODE_USE_FOUNDRY',
  };

  Map<String, String> get cleanEnvironment => {
        for (final e in _environment.entries)
          if (!blockedEnv.contains(e.key.toUpperCase())) e.key: e.value,
      };

  /// [readFiles] дозволяє лише читати файли з робочої папки (кадри відео).
  List<String> arguments(Map<String, Object?> schema, {bool readFiles = false}) => [
        '-p',
        '--output-format', 'json',
        '--tools', readFiles ? 'Read' : '', // без readFiles — жодних інструментів
        if (readFiles) ...['--allowedTools', 'Read(./**)'],
        '--no-session-persistence',
        '--strict-mcp-config',
        '--json-schema', jsonEncode(schema),
      ];

  /// Надсилає [prompt] і чекає JSON за [schema]. Збої мережі й тайм-аути
  /// повторюються до [attempts] разів; вичерпаний ліміт — одразу помилка.
  Future<ClaudeReply> ask(
    String prompt,
    Map<String, Object?> schema, {
    Future<void>? cancel,
    bool readFiles = false,
  }) async {
    await Directory(workDir).create(recursive: true);
    ClaudeException? last;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        return await _once(prompt, schema, cancel, readFiles);
      } on ClaudeException catch (e) {
        if (!e.retryable || attempt == attempts) rethrow;
        last = e;
        var stop = false;
        await Future.any([
          Future<void>.delayed(retryDelay * attempt),
          if (cancel != null) cancel.then((_) => stop = true),
        ]);
        if (stop) throw const ClaudeException('Скасовано');
      }
    }
    throw last ?? const ClaudeException('Claude не відповів');
  }

  Future<ClaudeReply> _once(
      String prompt, Map<String, Object?> schema, Future<void>? cancel, bool readFiles) async {
    final ProcessOutput out;
    try {
      out = await _runner.run(
        executable,
        arguments(schema, readFiles: readFiles),
        stdin: prompt,
        timeout: timeout,
        environment: cleanEnvironment,
        includeParentEnvironment: false,
        workingDirectory: workDir,
        cancel: cancel,
      );
    } on ProcessException catch (e) {
      throw ClaudeException('Не вдалося запустити Claude CLI: ${e.message}. '
          'Перевірте шлях у налаштуваннях.');
    }
    if (out.cancelled) throw const ClaudeException('Скасовано');
    if (out.timedOut) {
      throw ClaudeException(
          'Claude не відповів за ${timeout.inMinutes} хв', retryable: true);
    }
    return parse(out);
  }

  static final _resets = RegExp(r'resets?\s+(?:at\s+)?([^.\n"]+)', caseSensitive: false);

  /// Розбирає вивід `claude -p --output-format json`.
  static ClaudeReply parse(ProcessOutput out) {
    final text = out.stdout.trim();
    Map<String, Object?>? json;
    try {
      final decoded = jsonDecode(text.substring(text.indexOf('{')));
      if (decoded is Map<String, Object?>) json = decoded;
    } on Object {
      json = null;
    }
    final message = json == null ? out.combined : '${json['result'] ?? ''} ${out.stderr}';
    _throwKnown(message, json?['api_error_status']);

    if (json == null) {
      throw ClaudeException(
        'Claude повернув незрозумілу відповідь: ${_short(out.tail(2).isEmpty ? text : out.tail(2))}',
        retryable: out.exitCode != 0,
      );
    }
    if (json['is_error'] == true || json['subtype'] != 'success') {
      throw ClaudeException('Claude повідомив про помилку: ${_short('${json['result'] ?? json['subtype']}')}',
          retryable: true);
    }
    final structured = json['structured_output'];
    if (structured is Map<String, Object?>) {
      return ClaudeReply(structured, model: _model(json));
    }
    // Запасний шлях: JSON у тексті відповіді.
    final result = '${json['result'] ?? ''}';
    final start = result.indexOf('{');
    final end = result.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final data = jsonDecode(result.substring(start, end + 1));
        if (data is Map<String, Object?>) return ClaudeReply(data, model: _model(json));
      } on FormatException {
        // нижче
      }
    }
    throw const ClaudeException('Claude відповів не у форматі JSON', retryable: true);
  }

  static void _throwKnown(String message, Object? status) {
    final lower = message.toLowerCase();
    final limit = status == 429 ||
        lower.contains('usage limit') ||
        lower.contains('hit your limit') ||
        lower.contains('limit reached') ||
        lower.contains('rate limit');
    if (limit) {
      final resets = _resets.firstMatch(message)?.group(1)?.trim();
      throw ClaudeLimitException(
        'Ліміт Claude Pro вичерпано'
        '${resets == null ? '' : '. Оновиться: $resets'}'
        '. Поки можна зробити план без Claude.',
        resetsAt: resets,
      );
    }
    if (lower.contains('/login') ||
        lower.contains('not logged in') ||
        lower.contains('invalid api key') ||
        lower.contains('oauth token has expired') ||
        status == 401) {
      throw const ClaudeException(
          'Claude CLI не увійшов у акаунт. Відкрийте термінал, запустіть claude '
          'і виконайте /login під своїм Claude Pro.');
    }
    if (status == 529 || lower.contains('overloaded')) {
      throw const ClaudeException('Сервери Claude перевантажені', retryable: true);
    }
  }

  static String? _model(Map<String, Object?> json) {
    final usage = json['modelUsage'];
    return usage is Map && usage.isNotEmpty ? '${usage.keys.first}' : null;
  }

  static String _short(String s) => s.length > 300 ? '${s.substring(0, 300)}…' : s;
}
