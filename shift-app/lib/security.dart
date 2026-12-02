// PIN（暗証番号）と引き継ぎコードの扱い。平文で保存せず、塩（ランダムな文字列）つきで何度もハッシュ化して保存する。
//
// 注意：4桁のPINは組み合わせが1万通りしかない。端末の保存データを直接読める人（root化した端末など）には破られうる。
// このアプリのPINは「同じ端末を使う人どうしの、うっかりや出来心」を防ぐためのもの。

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'models.dart';

const pinLength = 4;
const maxPinFails = 5; // この回数まちがえると、一定時間ロックする
const pinLockDuration = Duration(minutes: 5);

final _rng = Random.secure();

String newSalt() => base64Url.encode(List<int>.generate(16, (_) => _rng.nextInt(256)));

/// 塩つきで繰り返しハッシュ化する（総当たりを遅くするため）。
String hashSecret(String secret, String salt, {int rounds = 20000}) {
  final saltBytes = utf8.encode(salt);
  var h = sha256.convert([...saltBytes, ...utf8.encode(secret)]).bytes;
  for (var i = 0; i < rounds; i++) {
    h = sha256.convert([...h, ...saltBytes]).bytes;
  }
  return base64Url.encode(h);
}

/// 比べる時間が一定になるようにして、答え合わせの時間から推測されないようにする。
bool _constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length && i < y.length; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}

bool verifySecret(String secret, String salt, String hash) => _constantTimeEquals(hashSecret(secret, salt), hash);

bool isValidPinFormat(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

/// 推測されやすいPIN（同じ数字、連番、よくある並び）。
bool isWeakPin(String pin) {
  if (!isValidPinFormat(pin)) return true;
  if (RegExp(r'^(\d)\1{3}$').hasMatch(pin)) return true; // 0000、1111…
  const seq = '0123456789';
  const rev = '9876543210';
  if (seq.contains(pin) || rev.contains(pin)) return true; // 1234、4321…
  const common = {'2580', '1357', '2468', '1212', '2121', '1004', '2020', '2021', '2022', '2023', '2024', '2025', '2026', '2027', '0123', '6969', '1122'};
  return common.contains(pin);
}

/// 読み間違えにくい文字だけで作る、引き継ぎコード（店長のPINを忘れたときに使う）。
String newRecoveryCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // 0/O、1/I を除く
  String part() => List.generate(5, (_) => alphabet[_rng.nextInt(alphabet.length)]).join();
  return '${part()}-${part()}-${part()}';
}

String normalizeRecoveryCode(String s) => s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

enum PinResult { ok, wrong, locked }

/// スタッフのPINを確かめる。まちがいを数え、続けてまちがえるとロックする。
PinResult checkStaffPin(Staff s, String pin, DateTime now) {
  final until = s.pinLockedUntil;
  if (until != null && now.isBefore(until)) return PinResult.locked;
  if (s.pinHash == null || s.pinSalt == null) return PinResult.wrong;
  if (verifySecret(pin, s.pinSalt!, s.pinHash!)) {
    s.pinFails = 0;
    s.pinLockedUntil = null;
    return PinResult.ok;
  }
  s.pinFails++;
  if (s.pinFails >= maxPinFails) {
    s.pinFails = 0;
    s.pinLockedUntil = now.add(pinLockDuration);
    return PinResult.locked;
  }
  return PinResult.wrong;
}

void setStaffPin(Staff s, String pin) {
  s.pinSalt = newSalt();
  s.pinHash = hashSecret(pin, s.pinSalt!);
  s.pinFails = 0;
  s.pinLockedUntil = null;
}

/// 店長のPINを確かめる。
PinResult checkManagerPin(AppData d, String pin, DateTime now) {
  final until = d.mgrLockedUntil;
  if (until != null && now.isBefore(until)) return PinResult.locked;
  if (d.mgrPinHash == null || d.mgrPinSalt == null) return PinResult.wrong;
  if (verifySecret(pin, d.mgrPinSalt!, d.mgrPinHash!)) {
    d.mgrFails = 0;
    d.mgrLockedUntil = null;
    return PinResult.ok;
  }
  d.mgrFails++;
  if (d.mgrFails >= maxPinFails) {
    d.mgrFails = 0;
    d.mgrLockedUntil = now.add(pinLockDuration);
    return PinResult.locked;
  }
  return PinResult.wrong;
}

/// 店長のPINと引き継ぎコードを設定する。戻り値は、画面に一度だけ見せる引き継ぎコード。
String setManagerPin(AppData d, String pin) {
  d.mgrPinSalt = newSalt();
  d.mgrPinHash = hashSecret(pin, d.mgrPinSalt!);
  d.mgrFails = 0;
  d.mgrLockedUntil = null;
  final code = newRecoveryCode();
  d.mgrRecoverySalt = newSalt();
  d.mgrRecoveryHash = hashSecret(normalizeRecoveryCode(code), d.mgrRecoverySalt!);
  return code;
}

/// 引き継ぎコードを確かめる（まちがいが続くとロック）。
PinResult checkRecoveryCode(AppData d, String code, DateTime now) {
  final until = d.mgrLockedUntil;
  if (until != null && now.isBefore(until)) return PinResult.locked;
  if (d.mgrRecoveryHash == null || d.mgrRecoverySalt == null) return PinResult.wrong;
  if (verifySecret(normalizeRecoveryCode(code), d.mgrRecoverySalt!, d.mgrRecoveryHash!)) {
    d.mgrFails = 0;
    d.mgrLockedUntil = null;
    return PinResult.ok;
  }
  d.mgrFails++;
  if (d.mgrFails >= maxPinFails) {
    d.mgrFails = 0;
    d.mgrLockedUntil = now.add(pinLockDuration);
    return PinResult.locked;
  }
  return PinResult.wrong;
}
