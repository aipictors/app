import 'package:aipictors/v2/core/models.dart';
import 'package:aipictors/v2/core/store_policy.dart';
import 'package:aipictors/v2/explore/video_search_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => StorePolicy.debugStrict = null);

  group('動画を探すの条件（Web の toVideoWorksWhere と同じ）', () {
    test('既定は人気順・動画だけ・R18 を含まない', () {
      StorePolicy.debugStrict = false;
      final w = toVideoWorksWhere();
      expect(w['workType'], 'VIDEO');
      expect(w['orderBy'], 'LIKES_COUNT');
      expect(w['sort'], 'DESC');
      expect(w['isNowCreatedAt'], true);
      expect(w['ratings'], AppContentFilter.ratings);
      expect(w['ratings'], isNot(contains('R18')));
      expect(w['ratings'], isNot(contains('R18G')));
      for (final k in ['search', 'tagNames', 'modelPostedIds', 'createdAtAfter', 'videoDurationSecondsMin', 'videoDurationSecondsMax']) {
        expect(w.containsKey(k), isFalse, reason: k);
      }
    });

    test('Android 版は全年齢だけ', () {
      StorePolicy.debugStrict = true;
      expect(toVideoWorksWhere()['ratings'], ['G']);
    });

    test('キーワードは題名・タグ・説明を探す', () {
      final w = toVideoWorksWhere(q: '猫', tag: '夏', modelIds: ['12', '34']);
      expect(w['search'], '猫');
      expect(w['searchInTags'], true);
      expect(w['searchInDescription'], true);
      expect(w['tagNames'], ['夏']);
      expect(w['modelPostedIds'], ['12', '34']);
    });

    test('並び順', () {
      expect(toVideoWorksWhere(sort: VideoSort.latest)['orderBy'], 'DATE_CREATED');
      expect(toVideoWorksWhere(sort: VideoSort.views)['orderBy'], 'VIEWS_COUNT');
      expect(toVideoWorksWhere(sort: VideoSort.bookmarks)['orderBy'], 'BOOKMARKS_COUNT');
    });

    test('長さ', () {
      Map<String, dynamic> of(VideoLength l) => toVideoWorksWhere(length: l);
      expect(of(VideoLength.all).containsKey('videoDurationSecondsMin'), isFalse);
      expect(of(VideoLength.short).containsKey('videoDurationSecondsMin'), isFalse);
      expect(of(VideoLength.short)['videoDurationSecondsMax'], 10);
      expect(of(VideoLength.medium)['videoDurationSecondsMin'], 11);
      expect(of(VideoLength.medium)['videoDurationSecondsMax'], 30);
      expect(of(VideoLength.long)['videoDurationSecondsMin'], 31);
      expect(of(VideoLength.long)['videoDurationSecondsMax'], 60);
      expect(of(VideoLength.xlong)['videoDurationSecondsMin'], 61);
      expect(of(VideoLength.xlong).containsKey('videoDurationSecondsMax'), isFalse);
    });

    test('期間は 24 時間が 1 時間、ほかは 1 日に丸める', () {
      final now = DateTime.utc(2026, 12, 30, 13, 47, 21);
      expect(videoPeriodStartIso(VideoPeriod.all, now: now), isNull);
      expect(videoPeriodStartIso(VideoPeriod.day, now: now), '2026-12-29T13:00:00.000Z');
      expect(videoPeriodStartIso(VideoPeriod.week, now: now), '2026-12-23T00:00:00.000Z');
      expect(videoPeriodStartIso(VideoPeriod.month, now: now), '2026-11-30T00:00:00.000Z');
      expect(videoPeriodStartIso(VideoPeriod.year, now: now), '2025-12-30T00:00:00.000Z');
      expect(toVideoWorksWhere(period: VideoPeriod.week, now: now)['createdAtAfter'], '2026-12-23T00:00:00.000Z');
    });
  });

  group('URL の条件', () {
    test('Web と同じ名前で読み、知らない値は既定にする', () {
      expect(parseVideoSort('new'), VideoSort.latest);
      expect(parseVideoSort('views'), VideoSort.views);
      expect(parseVideoSort('bookmarks'), VideoSort.bookmarks);
      expect(parseVideoSort('x'), VideoSort.popular);
      expect(parseVideoSort(null), VideoSort.popular);
      expect(parseVideoPeriod('month'), VideoPeriod.month);
      expect(parseVideoPeriod('x'), VideoPeriod.all);
      expect(parseVideoLength('xlong'), VideoLength.xlong);
      expect(parseVideoLength('x'), VideoLength.all);
      expect(videoToolById('kling')?.label, 'Kling');
      expect(videoToolById('nope'), isNull);
    });
  });

  group('つくった AI', () {
    test('検索語が AI の名前だけなら AI にする', () {
      expect(findVideoToolByQuery('minimax')?.id, 'minimax');
      expect(findVideoToolByQuery('MiniMax')?.id, 'minimax');
      expect(findVideoToolByQuery(' Mini Max ')?.id, 'minimax');
      expect(findVideoToolByQuery('クリング')?.id, 'kling');
      expect(findVideoToolByQuery('minimax 猫'), isNull);
      expect(findVideoToolByQuery(''), isNull);
    });

    test('モデル名から投稿機能のモデル ID を集め、一致しない AI は外す', () {
      final ids = toVideoToolModelIds([
        (name: 'MiniMax H3', workModelId: '10'),
        (name: 'minimax', workModelId: '11'),
        (name: 'minimax', workModelId: '11'),
        (name: 'Seedance 2', workModelId: null),
        (name: 'Grok Imagine', workModelId: '20'),
        (name: 'FLUX1D', workModelId: '30'),
      ]);
      expect(ids['minimax'], ['10', '11']);
      expect(ids['grok'], ['20']);
      expect(ids.containsKey('seedance'), isFalse);
      expect(ids.containsKey('flux'), isFalse);
    });
  });

  group('入口のタグ', () {
    test('2 本以上に付くタグを多い順に。自動の英語や番号つきは除く', () {
      final tags = collectVideoTags([
        ['夏', '動画', 'hair', 'Christmas-6f631206'],
        ['夏', '猫', 'AI動画'],
        ['猫', '夏'],
        ['犬'],
      ]);
      expect(tags, ['夏', '猫']);
    });

    test('きわどい語は全年齢の入口に出さない', () {
      expect(isAllAgesEntryTag('水着'), isFalse);
      expect(isAllAgesEntryTag('NSFW'), isFalse);
      expect(isAllAgesEntryTag('夏'), isTrue);
    });
  });
}
