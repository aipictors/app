import 'package:aipictors/v2/notifications/notifications_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('有料リクエストの通知は依頼の画面、ID が無い・0 のときは依頼の管理', () {
    expect(requestNotificationTarget('リクエスト「絵」が届きました', '123'), (appPath: '/requests/123', webUrl: null));
    expect(requestNotificationTarget('リクエスト「絵」が届きました', null), (appPath: '/requests', webUrl: null));
    expect(requestNotificationTarget('リクエスト「絵」が届きました', '0'), (appPath: '/requests', webUrl: null));
    expect(requestNotificationTarget('リクエスト「絵」が届きました', ''), (appPath: '/requests', webUrl: null));
  });

  test('公開リクエスト（ID が - 始まり）はアプリに画面が無いので Web で開く', () {
    expect(requestNotificationTarget('x', '-42'), (appPath: null, webUrl: 'https://www.aipictors.com/requests/open/42'));
  });

  test('LoRA の学習の通知は文末の画面へ。学習した LoRA のページはアプリ、学習の画面は Web', () {
    const done = 'LoRA「Sorane」の学習が終わりました。おすすめのプロンプト: blue hair /models/u/qcx789iqmntu';
    expect(requestNotificationTarget(done, '0'), (appPath: '/models/u/qcx789iqmntu', webUrl: null));
    expect(notificationBodyText(done), 'LoRA「Sorane」の学習が終わりました。おすすめのプロンプト: blue hair');

    const failed = 'LoRA「Sorane」の学習に失敗しました。コインは返しました /models/train';
    expect(requestNotificationTarget(failed, null), (appPath: null, webUrl: 'https://www.aipictors.com/models/train'));
    expect(notificationBodyText(failed), 'LoRA「Sorane」の学習に失敗しました。コインは返しました');
  });

  test('学習の通知でない文はそのまま出す', () {
    expect(notificationBodyText('リクエスト「/models/u/x」が届きました'), 'リクエスト「/models/u/x」が届きました');
    expect(notificationBodyText(null), isNull);
    expect(loraTrainingNotificationPath('リクエスト /models/u/x'), isNull);
  });
}
