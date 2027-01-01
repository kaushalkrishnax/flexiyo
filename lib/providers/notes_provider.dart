import 'package:flexiyo/models/note.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/music/itunes_music_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NotesState {
  const NotesState({
    this.notes = const [],
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.nextOffset = 0,
    this.hasLoaded = false,
    this.error,
  });

  final List<NoteItem> notes;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final int nextOffset;
  final bool hasLoaded;
  final String? error;

  NotesState copyWith({
    List<NoteItem>? notes,
    bool? loading,
    bool? loadingMore,
    bool? hasMore,
    int? nextOffset,
    bool? hasLoaded,
    String? error,
    bool clearError = false,
  }) {
    return NotesState(
      notes: notes ?? this.notes,
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      hasMore: hasMore ?? this.hasMore,
      nextOffset: nextOffset ?? this.nextOffset,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class NotesNotifier extends Notifier<NotesState> {
  static const _previewCacheTtl = Duration(seconds: 60);
  static const _maxPreviewCacheEntries = 20;
  final Map<String, ({NotePreview preview, DateTime cachedAt})> _previewCache =
      {};

  @override
  NotesState build() {
    ref.listen<String?>(
      authProvider.select((s) => s.activeProfileId),
      (previous, next) {
        if ((previous != null && next != previous) || next == null) {
          _previewCache.clear();
          state = const NotesState();
        }
      },
    );
    return const NotesState();
  }

  void hydrateFromBatch({
    required List<NoteItem> notes,
    required bool hasMore,
    required int nextOffset,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final active = notes.where((n) => n.expiresAt > now).toList();
    state = state.copyWith(
      notes: active,
      loading: false,
      loadingMore: false,
      hasMore: hasMore,
      nextOffset: nextOffset,
      hasLoaded: true,
      clearError: true,
    );
  }

  Future<void> load({bool forceRefresh = false}) async {
    final profile = ref.read(authProvider).activeProfile;
    if (profile == null) return;
    if (state.loading && !forceRefresh) return;

    state = state.copyWith(loading: true, clearError: true);
    try {
      final page =
          await ref.read(apiServiceProvider).getNotesPage(limit: 5, offset: 0);
      hydrateFromBatch(
        notes: page.notes,
        hasMore: page.hasMore,
        nextOffset: page.nextOffset,
      );
    } catch (e) {
      state = state.copyWith(
        loading: false,
        hasLoaded: true,
        error: e.toString(),
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loading || state.loadingMore || !state.hasMore) return;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await ref
          .read(apiServiceProvider)
          .getNotesPage(limit: 5, offset: state.nextOffset);
      final now = DateTime.now().millisecondsSinceEpoch;
      final existingIds = state.notes.map((n) => n.id).toSet();
      final incoming = page.notes
          .where((n) => n.expiresAt > now && !existingIds.contains(n.id))
          .toList();
      state = state.copyWith(
        notes: [...state.notes, ...incoming],
        loadingMore: false,
        hasMore: page.hasMore,
        nextOffset: page.nextOffset,
      );
    } catch (_) {
      state = state.copyWith(loadingMore: false);
    }
  }

  Future<NoteItem> createOrReplace({
    String? text,
    String? color,
    MusicTrackRef? music,
    required NoteAudience audience,
  }) async {
    final profile = ref.read(authProvider).activeProfile;
    final musicMap = music == null
        ? null
        : <String, dynamic>{
            'trackId': music.trackId,
            'title': music.title,
            'artist': music.artist,
            'artworkUrl': music.coverUrl,
            'previewUrl': music.previewUrl,
            'durationMs': music.durationMs,
          };

    final created = await ref.read(apiServiceProvider).createNote(
          text: text?.trim().isEmpty ?? true ? null : text!.trim(),
          color: color,
          music: musicMap,
          audience: audience.apiValue,
        );

    final hydrated = NoteItem(
      id: created.id,
      userId: created.userId.isNotEmpty ? created.userId : (profile?.id ?? ''),
      username: created.username.isNotEmpty
          ? created.username
          : (profile?.username ?? ''),
      name: created.name ?? profile?.name,
      avatarUrl: created.avatarUrl ?? profile?.avatarUrl,
      audience: created.audience,
      text: created.text,
      color: created.color,
      music: created.music,
      createdAt: created.createdAt,
      expiresAt: created.expiresAt,
      likeCount: created.likeCount ?? 0,
      likedByMe: false,
    );

    final myId = profile?.id ?? hydrated.userId;
    final others = state.notes.where((n) => n.userId != myId).toList();
    state = state.copyWith(notes: [hydrated, ...others], hasLoaded: true);
    return hydrated;
  }

  Future<void> deleteNote(String noteId) async {
    await ref.read(apiServiceProvider).deleteNote(noteId);
    _previewCache.remove(noteId);
    state = state.copyWith(
      notes: state.notes.where((n) => n.id != noteId).toList(),
    );
  }

  Future<void> toggleLike(NoteItem note) async {
    final nextLiked = !note.likedByMe;
    final previous = state.notes;
    state = state.copyWith(
      notes: state.notes
          .map((n) => n.id == note.id ? n.copyWith(likedByMe: nextLiked) : n)
          .toList(),
    );
    try {
      final api = ref.read(apiServiceProvider);
      final serverLiked = nextLiked
          ? await api.likeNote(note.id)
          : await api.unlikeNote(note.id);
      state = state.copyWith(
        notes: state.notes
            .map(
                (n) => n.id == note.id ? n.copyWith(likedByMe: serverLiked) : n)
            .toList(),
      );
    } catch (_) {
      state = state.copyWith(notes: previous);
      rethrow;
    }
  }

  Future<NotePreview?> fetchPreview(String noteId,
      {required int expiresAt}) async {
    if (DateTime.now().millisecondsSinceEpoch > expiresAt) {
      _previewCache.remove(noteId);
      return null;
    }
    final entry = _previewCache[noteId];
    if (entry != null) {
      final isFresh =
          DateTime.now().difference(entry.cachedAt) <= _previewCacheTtl;
      if (!isFresh || entry.preview.isExpired) {
        _previewCache.remove(noteId);
      } else {
        return entry.preview;
      }
    }
    final fetched = await ref.read(apiServiceProvider).getNotePreview(noteId);
    if (fetched != null && !fetched.isExpired) {
      if (_previewCache.length >= _maxPreviewCacheEntries) {
        _previewCache.remove(_previewCache.keys.first);
      }
      _previewCache[noteId] = (preview: fetched, cachedAt: DateTime.now());
      return fetched;
    }
    return null;
  }
}

final notesProvider = NotifierProvider<NotesNotifier, NotesState>(
  NotesNotifier.new,
);
