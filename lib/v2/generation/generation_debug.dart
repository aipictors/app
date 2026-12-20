/// 開発用の自動操作（debug_main.dart からだけ設定する。通常の起動では常に null）
///
/// 画面に触れずに各状態のスクリーンショットを撮るために使う。
/// models / lora / advanced / history / viewer / terms / chat:<文>（対話で送る） / chat-latest（一番新しい会話を開く）
class GenDebug {
  GenDebug._();

  static String? action;
}
