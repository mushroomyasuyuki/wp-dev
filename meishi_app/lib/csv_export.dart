/// CSVの1つのセル。Excel等で開いたとき、数式として実行されないようにする。
/// 「=」「@」で始まる値、または「+」「-」で始まり電話番号でない値の頭に「'」を付ける。
/// 名刺の読み取りや取り込んだCSVに、悪意のある数式が入っていても、実行されないようにするため。
String csvCell(String s) {
  var v = s;
  final danger =
      RegExp(r'^[=@\t\r]').hasMatch(v) ||
      (RegExp(r'^[+\-]').hasMatch(v) &&
          !RegExp(r'^[+\-][0-9\s().\-]*$').hasMatch(v));
  if (danger) v = "'$v";
  return '"${v.replaceAll('"', '""')}"';
}
