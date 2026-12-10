import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/idea.dart';
import '../services/idea_store.dart';
import 'providers.dart';

/// Стан банку ідей.
class IdeaBank {
  const IdeaBank({this.ideas = const [], this.selectedId, this.savedAt, this.message});

  /// Найновіші зверху.
  final List<Idea> ideas;
  final String? selectedId;
  final DateTime? savedAt;

  /// Помилка збереження чи читання.
  final String? message;

  Idea? get selected => ideas.where((i) => i.id == selectedId).firstOrNull;

  IdeaBank copyWith({
    List<Idea>? ideas,
    String? Function()? selectedId,
    DateTime? savedAt,
    String? Function()? message,
  }) => IdeaBank(
    ideas: ideas ?? this.ideas,
    selectedId: selectedId == null ? this.selectedId : selectedId(),
    savedAt: savedAt ?? this.savedAt,
    message: message == null ? this.message : message(),
  );
}

/// Скільки чекати після останньої зміни, перш ніж писати на диск.
final ideaSaveDelayProvider = Provider<Duration>((ref) => const Duration(milliseconds: 700));

class IdeaController extends AsyncNotifier<IdeaBank> {
  Timer? _timer;
  IdeaStore? _store;
  List<Idea>? _unsaved;
  Future<void> _writing = Future.value();

  @override
  Future<IdeaBank> build() async {
    final dir = await ref.watch(settingsProvider.selectAsync((s) => s.projectsDir));
    final store = _store = IdeaStore(dir);
    ref.onDispose(() {
      _timer?.cancel();
      _write(store);
    });
    final loaded = await store.load();
    return IdeaBank(
      ideas: loaded.ideas,
      selectedId: loaded.ideas.firstOrNull?.id,
      message: loaded.broken == null
          ? null
          : 'Файл ідей пошкоджений. Копію збережено: ${loaded.broken}',
    );
  }

  IdeaBank? get _bank => state.value;

  void select(String id) {
    final bank = _bank;
    if (bank != null) state = AsyncData(bank.copyWith(selectedId: () => id));
  }

  /// Нова порожня ідея. Якщо така вже є, просто вибирає її.
  void add() {
    final bank = _bank;
    if (bank == null) return;
    final empty = bank.ideas.where((i) => i.isEmpty).firstOrNull;
    if (empty != null) return select(empty.id);
    final idea = Idea.create();
    _apply(bank.copyWith(ideas: [idea, ...bank.ideas], selectedId: () => idea.id));
  }

  /// Змінює ідею [id].
  void edit(String id, Idea Function(Idea idea) change) {
    final bank = _bank;
    if (bank == null) return;
    _apply(
      bank.copyWith(
        ideas: [
          for (final idea in bank.ideas)
            idea.id == id ? change(idea).copyWith(updatedAt: DateTime.now()) : idea,
        ],
      ),
    );
  }

  void delete(String id) {
    final bank = _bank;
    if (bank == null) return;
    final index = bank.ideas.indexWhere((i) => i.id == id);
    if (index < 0) return;
    final ideas = [...bank.ideas]..removeAt(index);
    final next = bank.selectedId != id
        ? bank.selectedId
        : ideas.isEmpty
        ? null
        : ideas[index.clamp(0, ideas.length - 1)].id;
    _apply(bank.copyWith(ideas: ideas, selectedId: () => next));
  }

  void dismissMessage() {
    final bank = _bank;
    if (bank != null) state = AsyncData(bank.copyWith(message: () => null));
  }

  void _apply(IdeaBank bank) {
    state = AsyncData(bank);
    _unsaved = bank.ideas;
    _timer?.cancel();
    _timer = Timer(ref.read(ideaSaveDelayProvider), flush);
  }

  /// Дописує незбережене зараз (перед закриттям програми).
  Future<void> flush() {
    _timer?.cancel();
    final store = _store;
    return store == null ? Future.value() : _write(store);
  }

  /// Записи йдуть по черзі, щоб два не писали той самий тимчасовий файл.
  Future<void> _write(IdeaStore store) {
    final ideas = _unsaved;
    if (ideas == null) return _writing;
    _unsaved = null;
    return _writing = _writing.then((_) async {
      try {
        await store.save(ideas);
        final bank = ref.mounted ? _bank : null;
        if (bank != null) {
          state = AsyncData(bank.copyWith(savedAt: DateTime.now(), message: () => null));
        }
      } on FileSystemException catch (e) {
        _unsaved ??= ideas; // спробуємо знову при наступній зміні
        final bank = ref.mounted ? _bank : null;
        if (bank != null) {
          state = AsyncData(bank.copyWith(message: () => 'Не вдалося зберегти ідеї: ${e.message}'));
        }
      }
    });
  }
}

final ideaControllerProvider = AsyncNotifierProvider<IdeaController, IdeaBank>(IdeaController.new);
