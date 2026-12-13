import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  Future<List<Todo>> all(FakeNotesRepo repo) => repo.watchTodos().first;

  test('add, complete, reopen, delete', () async {
    final repo = FakeNotesRepo();
    final added = await repo.upsertTodo(
      Todo(id: 'x', title: '  Call Sam\n', createdAt: DateTime(2026), updatedAt: DateTime(2026)),
    );
    expect(added.title, 'Call Sam');
    final done = await repo.upsertTodo(added.completed(true, DateTime(2026, 2)));
    expect((done.done, done.doneAt), (true, DateTime(2026, 2)));
    final reopened = await repo.upsertTodo(done.completed(false, DateTime(2026, 3)));
    expect((reopened.done, reopened.doneAt), (false, null));
    await repo.deleteTodo('x');
    expect((await all(repo)).where((t) => t.id == 'x'), isEmpty);
    await expectLater(
      repo.upsertTodo(reopened.edited(title: ' ', projectId: null, due: null)),
      throwsArgumentError,
    );
  });

  test('sections: overdue by date, open with undated last, completed newest first', () {
    final now = DateTime(2026, 12, 12, 15);
    Todo todo(String id, {int? day, DateTime? doneAt}) => Todo(
      id: id,
      title: id,
      due: day == null ? null : DateTime(2026, 12, day),
      done: doneAt != null,
      doneAt: doneAt,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final s = sortTodos([
      todo('undated'),
      todo('today', day: 12),
      todo('later', day: 20),
      todo('late', day: 11),
      todo('later-still-late', day: 2),
      todo('first', doneAt: DateTime(2026, 12, 1)),
      todo('second', day: 1, doneAt: DateTime(2026, 12, 5)),
    ], now);
    expect(s.overdue.map((t) => t.id), ['later-still-late', 'late']);
    expect(s.open.map((t) => t.id), ['today', 'later', 'undated']);
    expect(s.completed.map((t) => t.id), ['second', 'first']);
  });

  test('lists show the first line', () {
    final t = Todo(id: 'a', title: 'One\nTwo', createdAt: DateTime(2026), updatedAt: DateTime(2026));
    expect(t.firstLine, 'One');
  });
}
