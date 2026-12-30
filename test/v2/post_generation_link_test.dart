import 'dart:convert';
import 'dart:typed_data';

import 'package:aipictors/v2/core/api.dart';
import 'package:aipictors/v2/post/post_api.dart';
import 'package:aipictors/v2/post/upload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => Api.debugMutationHandler = null);

  test('生成履歴から選んだ画像は、投稿した作品とつなぐ（投稿済みの印）', () async {
    final sent = <Map<String, dynamic>?>[];
    Api.debugMutationHandler = (doc, vars) async {
      expect(doc, contains(r'linkWorkToGenerations(workId: $workId'));
      sent.add(vars);
      return {'linkWorkToGenerations': 1};
    };
    await PostApi.linkWorkToGenerations('w1', ['n1', 'n2']);
    expect(sent, [
      {'workId': 'w1', 'generationNanoids': ['n1', 'n2']},
    ]);
  });

  test('生成画像がなければ送らない・つなぐのに失敗しても投稿は失敗にしない', () async {
    var calls = 0;
    Api.debugMutationHandler = (doc, vars) async {
      calls++;
      throw const ApiException('失敗');
    };
    await PostApi.linkWorkToGenerations('w1', const []);
    expect(calls, 0);
    await PostApi.linkWorkToGenerations('w1', ['n1']);
    expect(calls, 1);
  });

  group('再試行で見つけた同じ画像の作品', () {
    const started = 1000000;

    test('自分の作品で、投稿を始めたあとにできたものだけ今回の投稿とみなす', () {
      bool check(String? user, int createdAt) => PostApi.isThisPostsWork(existingUserId: user, viewerId: 'me', createdAt: createdAt, startedAt: started);
      expect(check('me', started + 5), isTrue);
      // 時計のずれ（120 秒）までは許す
      expect(check('me', started - 120), isTrue);
      // 投稿を始める前からある作品（コラムの表紙に同じ画像を使った等）は今回の投稿ではない
      expect(check('me', started - 121), isFalse);
      expect(check('me', started - 86400), isFalse);
      // 他人の作品・ログイン情報が読めないときは今回の投稿ではない
      expect(check('other', started + 5), isFalse);
      expect(PostApi.isThisPostsWork(existingUserId: null, viewerId: null, createdAt: started, startedAt: started), isFalse);
    });
  });

  group('PNG の生成情報', () {
    Uint8List png(List<int> chunk, String type) {
      final b = BytesBuilder()
        ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add([0, 0, 0, chunk.length])
        ..add(ascii.encode(type))
        ..add(chunk)
        ..add([0, 0, 0, 0]);
      return b.toBytes();
    }

    test('読める PNG は生成情報を返す', () {
      final chunk = [...ascii.encode('parameters'), 0, ...utf8.encode('1girl\nSteps: 20, Seed: 42')];
      expect(ImageTools.readGenerationParams(png(chunk, 'tEXt'))?.prompt, '1girl');
    });

    test('壊れていて読めない PNG でも例外にせず、読めなかったものとして扱う', () {
      // iTXt の「parameters」の後ろが切れている
      expect(ImageTools.readGenerationParams(png([...ascii.encode('parameters'), 0], 'iTXt')), isNull);
      // PNG の見た目だけで中身が足りない
      expect(ImageTools.readGenerationParams(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])), isNull);
      expect(ImageTools.readGenerationParams(Uint8List(0)), isNull);
    });
  });
}
