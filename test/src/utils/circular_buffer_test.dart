import 'package:flutter_test/flutter_test.dart';
import 'package:xterm_plus/src/utils/circular_buffer.dart';

class IndexedValue<T> with IndexedItem {
  T value;

  IndexedValue(this.value);

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) {
    if (other is IndexedValue) {
      return other.value == value;
    }
    if (other is T) {
      return other == value;
    }
    return false;
  }

  @override
  String toString() {
    return 'IndexedValue($value), index: ${attached ? index : null}}';
  }
}

extension ToIndexedValue<T> on T {
  IndexedValue<T> get indexed => IndexedValue(this);
}

void main() {
  group("IndexAwareCircularBuffer", () {
    test("insertAll that only fills the list trims nothing", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<String>>(3);
      cl.pushAll(['a'.indexed, 'b'.indexed]);

      cl.insertAll(1, ['x'.indexed, 'y'.indexed]);

      expect(cl.toList().map((e) => e.value), ['x', 'y', 'b']);
    });

    test("normal creation test", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(1000);

      expect(cl, isNotNull);
      expect(cl.maxLength, 1000);
    });

    test("change max value", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(2000);
      expect(cl.maxLength, 2000);
      cl.maxLength = 3000;
      expect(cl.maxLength, 3000);
    });

    test("shrinking max value detaches trimmed items and keeps indexes", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(5);
      final items = List<IndexedValue<int>>.generate(
        5,
        (index) => IndexedValue(index),
      );
      cl.pushAll(items);

      cl.maxLength = 3;

      expect(cl.maxLength, 3);
      expect(cl.length, 3);
      expect(items[0].attached, isFalse);
      expect(items[1].attached, isFalse);
      expect(cl[0], 2.indexed);
      expect(cl[1], 3.indexed);
      expect(cl[2], 4.indexed);
      expect(items[2].index, 0);
      expect(items[4].index, 2);
    });

    test("circle works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      expect(cl.maxLength, 10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[9], 9.indexed);

      cl.push(IndexedValue(10));

      expect(cl.length, 10);
      expect(cl[0], 1.indexed);
      expect(cl[9], 10.indexed);
    });

    test("change max value after circle", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(15, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);

      cl.maxLength = 20;

      expect(cl.length, 10);
      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);

      cl.pushAll(
        List<int>.generate(5, (index) => 15 + index).map(IndexedValue.new),
      );

      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);
      expect(cl[14], 19.indexed);
    });

    // test("setting the length erases trail", () {
    //   final cl = CircularList<Box<int>>(10);
    //   cl.pushAll(List<int>.generate(10, (index) => index).map(Box.new));

    //   expect(cl.length, 10);
    //   expect(cl[0], 0.box);
    //   expect(cl[9], 9.box);

    //   cl.length = 5;

    //   expect(cl.length, 5);
    //   expect(cl[0], 0.box);
    //   expect(() => cl[5], throwsRangeError);
    // });

    test("foreach works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      final collectedItems = List<int>.empty(growable: true);

      cl.forEach((item) {
        collectedItems.add(item.value);
      });

      expect(collectedItems.length, 10);
      expect(collectedItems[0], 0);
      expect(collectedItems[9], 9);
    });

    test("index operator set works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl[5] = IndexedValue(50);

      expect(cl[5], 50.indexed);
    });

    test("clear works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl[5], 5.indexed);

      cl.clear();

      expect(cl.length, 0);
      expect(() => cl[5], throwsRangeError);
    });

    test("pop works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[9], 9.indexed);

      final val = cl.pop();

      expect(val, 9.indexed);
      expect(cl.length, 9);
      expect(() => cl[9], throwsRangeError);
      expect(cl[8], 8.indexed);
    });

    test("pop on empty throws", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      expect(() => cl.pop(), throwsA(anything));
    });

    test("remove one works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5);

      expect(cl.length, 9);
      expect(cl[5], 6.indexed);
    });

    test("remove multiple works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5, 3);

      expect(cl.length, 7);
      expect(cl[5], 8.indexed);
    });

    test("remove circle works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(15, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 5.indexed);

      cl.remove(0, 9);

      expect(cl.length, 1);
      expect(cl[0], 14.indexed);
    });

    test("remove at length is a no-op", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(List<int>.generate(3, (index) => index).map(IndexedValue.new));

      cl.remove(3);

      expect(cl.length, 3);
      expect(cl[0], 0.indexed);
      expect(cl[2], 2.indexed);
    });

    test("remove past length throws without corrupting the buffer", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(List<int>.generate(3, (index) => index).map(IndexedValue.new));

      expect(() => cl.remove(4), throwsRangeError);
      expect(cl.length, 3);
      expect(cl[0], 0.indexed);
      expect(cl[2], 2.indexed);
    });

    test("remove too much works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5, 10);

      expect(cl.length, 5);
      expect(cl[0], 0.indexed);
    });

    test("insert works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(List<int>.generate(5, (index) => index).map(IndexedValue.new));
      expect(cl.length, 5);
      expect(cl[0], 0.indexed);
      cl.insert(0, IndexedValue(100));

      expect(cl.length, 6);
      expect(cl[0], 100.indexed);
      expect(cl[1], 0.indexed);
    });

    test("insert circular works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insert(1, IndexedValue(100));

      expect(cl.length, 10);
      expect(cl[0], 100.indexed); //circle leads to 100 moving one index down
      expect(cl[1], 1.indexed);
    });

    test("insert circular immediately remove works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insert(0, IndexedValue(100));

      expect(cl.length, 10);
      expect(cl[0], 0.indexed); //the inserted 100 fell over immediately
      expect(cl[1], 1.indexed);
    });

    test("insertAll validates index even for empty insertions", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(3);
      cl.pushAll([1.indexed, 2.indexed]);

      expect(() => cl.insertAll(-1, []), throwsRangeError);
      expect(() => cl.insertAll(3, []), throwsRangeError);
      expect(() => cl.insertAll(2, []), returnsNormally);
      expect(cl.toList(), [1.indexed, 2.indexed]);
    });

    test("insert all works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insertAll(
        2,
        List<int>.generate(
          2,
          (index) => 20 + index,
        ).map(IndexedValue.new).toList(),
      );

      expect(cl.length, 10);
      expect(cl[0], 20.indexed);
      expect(cl[1], 21.indexed);
      expect(cl[3], 3.indexed);
      expect(cl[9], 9.indexed);
    });

    test("trim start works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      final items = List<int>.generate(
        10,
        (index) => index,
      ).map(IndexedValue.new).toList();
      cl.pushAll(items);
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.trimStart(5);

      expect(cl.length, 5);
      expect(cl[0], 5.indexed);
      expect(cl[1], 6.indexed);
      expect(cl[4], 9.indexed);
      expect(items[0].attached, isFalse);
      expect(items[4].attached, isFalse);
      expect(items[5].index, 0);
      expect(items[9].index, 4);
    });

    test("trim start with more than length works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.trimStart(15);

      expect(cl.length, 0);
    });

    test('replaceWith detaches overflow replacement items', () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(3);
      final items = List<IndexedValue<int>>.generate(
        5,
        (index) => IndexedValue(index),
      );
      cl.pushAll(items.take(3));

      cl.replaceWith(items);

      expect(cl.length, 3);
      expect(items[0].attached, isFalse);
      expect(items[1].attached, isFalse);
      expect(cl[0], 2.indexed);
      expect(cl[1], 3.indexed);
      expect(cl[2], 4.indexed);
      expect(items[2].index, 0);
      expect(items[4].index, 2);
    });

    test('replaceWith after the buffer has wrapped', () {
      // A full buffer that has been pushed to has a non-zero start. The
      // replacement has to land where the reset start reads it, or the
      // buffer is left with holes (SERVERBOX-O, SERVERBOX-16).
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(4);
      cl.pushAll(List.generate(6, (i) => IndexedValue(i)));

      cl.replaceWith([10.indexed, 11.indexed, 12.indexed]);

      expect(cl.length, 3);
      expect(cl.toList(), [10.indexed, 11.indexed, 12.indexed]);
      expect(cl[2].index, 2);
      expect(cl.pop(), 12.indexed);
    });

    test('refuses an item that is stored elsewhere, changing nothing', () {
      // Readable from two slots with an index naming one: the shape of the
      // scroll bug behind SERVERBOX-28. Refused in release builds too, and
      // before anything moves.
      final a = IndexAwareCircularBuffer<IndexedValue<int>>(4);
      final b = IndexAwareCircularBuffer<IndexedValue<int>>(4);
      final x = IndexedValue(1);
      final y = IndexedValue(2);
      a.pushAll([x, y]);
      final z = IndexedValue(9);
      b.push(z);

      expect(() => a[1] = x, throwsStateError);
      expect(() => a.insert(0, y), throwsStateError);
      expect(() => b.push(x), throwsStateError);
      expect(() => b.replaceWith([x]), throwsStateError);
      expect(() => b.replaceWith([z, z]), throwsStateError);

      expect(a.toList(), [x, y]);
      expect([x.index, y.index], [0, 1]);
      expect(b.toList(), [z]);
      expect(z.index, 0);

      // Re-storing an item in its own slot, moving one with swap, and
      // replacing a buffer with its own items stay allowed.
      a[0] = x;
      a[1] = a.swap(0, IndexedValue(3));
      expect(a[1], same(x));
      expect(x.index, 1);
      a.replaceWith([x, a[0]]);
      expect(a[0], same(x));
    });

    test('can track index of items', () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(3);
      final item0 = IndexedValue(0);
      final item1 = IndexedValue(1);
      final item2 = IndexedValue(2);

      cl.pushAll([item0, item1, item2]);

      expect(item0.index, 0);
      expect(item1.index, 1);
      expect(item2.index, 2);

      final item3 = IndexedValue(3);
      cl.push(item3);

      expect(item0.attached, false);
      expect(item1.index, 0);
      expect(item2.index, 1);
      expect(item3.index, 2);

      final item11 = IndexedValue(4);
      cl.insert(1, item11);

      expect(item0.attached, false);
      expect(item1.attached, false);
      expect(item11.index, 0);
      expect(item2.index, 1);
      expect(item3.index, 2);

      cl.remove(0, 2);

      expect(item11.attached, false);
      expect(item2.attached, false);
      expect(item3.index, 0);
    });
  });

  group('IndexAwareCircularBuffer eviction', () {
    IndexAwareCircularBuffer<IndexedValue<int>> full(List<int> values) {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(values.length);
      cl.pushAll(values.map((v) => v.indexed));
      return cl;
    }

    List<int> evictedFrom(
      IndexAwareCircularBuffer<IndexedValue<int>> cl,
      void Function() change,
    ) {
      final out = <int>[];
      void listener(IndexedValue<int> item) => out.add(item.value);

      cl.addEvictListener(listener);
      change();
      cl.removeEvictListener(listener);
      return out;
    }

    test('push into a full list evicts the oldest', () {
      final cl = full([1, 2, 3]);
      expect(evictedFrom(cl, () => cl.push(4.indexed)), [1]);
      expect(cl.toList().map((e) => e.value), [2, 3, 4]);
    });

    test('insert into a full list evicts the oldest', () {
      final cl = full([1, 2, 3]);
      expect(evictedFrom(cl, () => cl.insert(2, 9.indexed)), [1]);
      expect(cl.toList().map((e) => e.value), [2, 9, 3]);
    });

    test('insert at the front of a full list evicts the new item', () {
      final cl = full([1, 2, 3]);
      expect(evictedFrom(cl, () => cl.insert(0, 9.indexed)), [9]);
      expect(cl.toList().map((e) => e.value), [1, 2, 3]);
    });

    test('trimStart, clear and a smaller maxLength evict in order', () {
      var cl = full([1, 2, 3, 4]);
      expect(evictedFrom(cl, () => cl.trimStart(2)), [1, 2]);
      cl = full([1, 2, 3, 4]);
      expect(evictedFrom(cl, () => cl.maxLength = 1), [1, 2, 3]);
      cl = full([1, 2, 3]);
      expect(evictedFrom(cl, cl.clear), [1, 2, 3]);
    });

    test('replaceWith evicts only what does not fit', () {
      final cl = full([1, 2]);
      final replacement = [5.indexed, 6.indexed, 7.indexed];
      expect(evictedFrom(cl, () => cl.replaceWith(replacement)), [5]);
      expect(cl.toList().map((e) => e.value), [6, 7]);
    });

    test('overwrites, swaps, pops and removes evict nothing', () {
      final cl = full([1, 2, 3, 4]);
      expect(
        evictedFrom(cl, () {
          cl[3] = 9.indexed;
          cl[2] = cl.swap(1, 8.indexed);
          cl.pop();
          cl.remove(0);
        }),
        isEmpty,
      );
    });

    test('a removed listener is not called', () {
      final cl = full([1, 2]);
      final out = <int>[];
      void listener(IndexedValue<int> item) => out.add(item.value);
      cl.addEvictListener(listener);
      cl.removeEvictListener(listener);
      cl.push(3.indexed);
      expect(out, isEmpty);
    });
  });
}
