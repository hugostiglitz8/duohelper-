/// Questions to the helper that wait for an answer.
///
/// Each gets a number ("n") that comes back with the answer, so that a late one
/// can't count for a newer question. Helpers from before 2026-12-27 don't send
/// it back; they answer in order, so theirs is the oldest question still open.
class DuoQuestions {
  static int _last = 0;

  final _open = <_Question>[];

  /// The message to send. [answer] hears at most one answer, maybe long after
  /// anybody waits for it.
  Map<String, dynamic> ask(Map<String, dynamic> message,
      void Function(Map<String, dynamic>) answer) {
    final now = DateTime.now();
    // It isn't coming anymore.
    _open.removeWhere((q) => now.difference(q.at) > const Duration(minutes: 1));
    _open.add(_Question(++_last, now, answer));
    return {...message, 'n': _last};
  }

  void answered(Map<String, dynamic> m) {
    final n = m['n'];
    final i = n == null
        ? (_open.isEmpty ? -1 : 0)
        : _open.indexWhere((q) => q.n == n);
    if (i >= 0) _open.removeAt(i).answer(m);
  }

  /// The connection ended.
  void reset() => _open.clear();
}

class _Question {
  final int n;
  final DateTime at;
  final void Function(Map<String, dynamic>) answer;
  _Question(this.n, this.at, this.answer);
}
