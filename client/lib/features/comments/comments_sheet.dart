import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../core/models.dart';
import '../../l10n/app_strings.dart';

class CommentsSheet extends ConsumerStatefulWidget {
  const CommentsSheet({super.key, required this.mediaId});

  final String mediaId;

  static Future<void> show(BuildContext context, String mediaId) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1D24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.72,
        child: CommentsSheet(mediaId: mediaId),
      ),
    );
  }

  @override
  ConsumerState<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<CommentsSheet> {
  final _authorController = TextEditingController();
  final _contentController = TextEditingController();
  final _uuid = const Uuid();

  List<CommentItem> _comments = const [];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  bool _submitting = false;
  String? _error;

  // Deduplication token bound strictly to the exact `(author, content)` snapshot.
  // If the user modifies either field after a failed submit, a fresh client_id is minted
  // so edits are never discarded by server-side deduplication.
  String? _pendingClientId;
  String? _pendingPayloadSignature;

  @override
  void initState() {
    super.initState();
    _authorController.addListener(_onDraftChanged);
    _contentController.addListener(_onDraftChanged);
    unawaited(_load());
  }

  void _onDraftChanged() {
    if (_pendingPayloadSignature == null) return;
    final currentSig = '${_authorController.text.trim()}\u0000${_contentController.text.trim()}';
    if (currentSig != _pendingPayloadSignature) {
      _pendingClientId = null;
      _pendingPayloadSignature = null;
    }
  }

  @override
  void dispose() {
    _authorController.removeListener(_onDraftChanged);
    _contentController.removeListener(_onDraftChanged);
    _authorController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final page = await api.fetchComments(widget.mediaId, limit: 20);
      if (!mounted) return;
      setState(() {
        _comments = page.items;
        _nextCursor = page.nextCursor;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextCursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final api = ref.read(apiClientProvider);
      final page = await api.fetchComments(
        widget.mediaId,
        cursor: _nextCursor,
        limit: 20,
      );
      if (!mounted) return;
      setState(() {
        _comments = [..._comments, ...page.items];
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _submit(AppStrings s) async {
    final content = _contentController.text.trim();
    if (content.isEmpty || _submitting) return;
    final authorRaw = _authorController.text.trim();
    final author = authorRaw.isEmpty ? s.defaultAuthor : authorRaw;

    final sig = '$authorRaw\u0000$content';
    if (_pendingClientId == null || _pendingPayloadSignature != sig) {
      _pendingClientId = _uuid.v4();
      _pendingPayloadSignature = sig;
    }
    final clientId = _pendingClientId!;
    setState(() => _submitting = true);

    try {
      final api = ref.read(apiClientProvider);
      final created = await api.createComment(
        mediaId: widget.mediaId,
        clientId: clientId,
        authorName: author,
        content: content,
      );
      if (!mounted) return;
      final alreadyPresent = _comments.any((c) => c.id == created.id);
      setState(() {
        if (!alreadyPresent) {
          _comments = [created, ..._comments];
          ref.read(mediaRepositoryProvider).incrementCommentCount(widget.mediaId);
        }
        _contentController.clear();
        _pendingClientId = null;
        _pendingPayloadSignature = null;
        _submitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.commentSent)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.commentFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Text(
                  '${s.comments} (${_comments.length}${_nextCursor != null ? '+' : ''})',
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(s.loadFailed, style: const TextStyle(color: Colors.white70)),
                            const SizedBox(height: 8),
                            OutlinedButton(onPressed: _load, child: Text(s.retry)),
                          ],
                        ),
                      )
                    : _comments.isEmpty
                        ? Center(
                            child: Text(s.noComments, style: const TextStyle(color: Colors.white54)),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            itemCount: _comments.length + (_nextCursor != null ? 1 : 0),
                            itemBuilder: (context, idx) {
                              if (idx == _comments.length) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: TextButton(
                                    onPressed: _loadingMore ? null : _loadMore,
                                    child: Text(_loadingMore ? s.loading : s.loadMore),
                                  ),
                                );
                              }
                              final c = _comments[idx];
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.authorName,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    // Plain Text only (never render HTML).
                                    Text(
                                      c.content,
                                      style: const TextStyle(color: Colors.white, fontSize: 14),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              children: [
                TextField(
                  controller: _authorController,
                  maxLength: 32,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: s.nickname,
                    hintStyle: const TextStyle(color: Colors.white38),
                    counterText: '',
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white10,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _contentController,
                        maxLength: 500,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: s.writeComment,
                          hintStyle: const TextStyle(color: Colors.white38),
                          counterText: '',
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white10,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _submit(s),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _submitting ? null : () => _submit(s),
                      child: Text(s.send),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
