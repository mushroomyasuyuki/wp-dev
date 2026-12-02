// PINに関わる一連の操作（設定する、確かめる、忘れたとき）。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../models.dart';
import '../security.dart';
import 'common.dart';
import 'pin_pad.dart';

String lockMessage(DateTime? until, DateTime now) {
  final mins = until == null ? 5 : (until.difference(now).inSeconds / 60).ceil().clamp(1, 60);
  return 'まちがいが続いたので、いったん止めました。あと約$mins分たってから、もう一度入れてください。';
}

Future<bool> _push(BuildContext context, Widget page) async {
  final ok = await Navigator.push<bool>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => page));
  return ok ?? false;
}

/// 新しいPINを2回入れて決める。決めたPINを返す。やめたら null。
Future<String?> chooseNewPin(BuildContext context, {required String title, String? subtitle}) async {
  String? first;
  final result = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _ChoosePinPage(title: title, subtitle: subtitle, onChosen: (p) => first = p),
    ),
  );
  return result ?? first;
}

class _ChoosePinPage extends StatefulWidget {
  const _ChoosePinPage({required this.title, this.subtitle, required this.onChosen});
  final String title;
  final String? subtitle;
  final void Function(String) onChosen;

  @override
  State<_ChoosePinPage> createState() => _ChoosePinPageState();
}

class _ChoosePinPageState extends State<_ChoosePinPage> {
  String? _first;
  int _round = 0; // PinPad を作り直して、入力を空にする

  @override
  Widget build(BuildContext context) {
    final confirming = _first != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(''),
        leading: IconButton(icon: const Icon(Icons.close), tooltip: 'やめる', onPressed: () => Navigator.pop(context)),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: PinPad(
              key: ValueKey('$_round-$confirming'),
              title: confirming ? 'もう一度、同じ番号を入れてください' : widget.title,
              subtitle: confirming ? null : (widget.subtitle ?? '誕生日や、1234 のような、人に知られやすい番号は避けてください。'),
              onSubmit: (pin) async {
                if (!confirming) {
                  if (isWeakPin(pin)) return '推測されやすい番号です。別の番号にしてください。';
                  setState(() {
                    _first = pin;
                    _round++;
                  });
                  return null;
                }
                if (pin != _first) {
                  setState(() {
                    _first = null;
                    _round++;
                  });
                  return '番号が合いませんでした。最初からやり直してください。';
                }
                widget.onChosen(pin);
                await Future<void>.delayed(const Duration(milliseconds: 150));
                if (context.mounted) Navigator.pop(context, pin);
                return null;
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 店長のPINを決める（最初の1回）。引き継ぎコードを一度だけ見せる。成功なら true。
Future<bool> setupManagerPin(BuildContext context, AppState state) async {
  final pin = await chooseNewPin(context, title: '店長用のPINを決めてください', subtitle: '打刻の画面を終えるときや、打刻を直すときに使います。スタッフには教えないでください。');
  if (pin == null || !context.mounted) return false;
  late String code;
  await state.update((d) => code = setManagerPin(d, pin));
  if (!context.mounted) return true;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: const Text('引き継ぎコード', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('店長のPINを忘れたときに使います。この画面は一度しか出ません。紙に書くなどして、スタッフに見えない所に保管してください。', style: TextStyle(height: 1.6, fontSize: 13)),
          const SizedBox(height: 12),
          Center(child: SelectableText(code, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 2))),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: code)),
          child: const Text('コピーする'),
        ),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('控えました')),
      ],
    ),
  );
  state.unlockManager();
  return true;
}

/// 店長のPINを入れてもらう。成功なら true。まだ決めていないときは、先に決める。
Future<bool> verifyManager(BuildContext context, AppState state, {String title = '店長のPINを入れてください', bool allowRecovery = true}) async {
  if (!state.data.hasManagerPin) return setupManagerPin(context, state);
  final ok = await _push(
    context,
    PinPage(
      title: title,
      subtitle: '店長だけが知っているPINです。',
      onSubmit: (pin) async {
        final now = state.clock();
        late PinResult r;
        await state.update((d) => r = checkManagerPin(d, pin, now));
        return switch (r) {
          PinResult.ok => null,
          PinResult.wrong => 'PINがちがいます。',
          PinResult.locked => lockMessage(state.data.mgrLockedUntil, now),
        };
      },
      footer: allowRecovery
          ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Builder(
                builder: (c) => TextButton(
                  onPressed: () async {
                    final recovered = await recoverManagerPin(c, state);
                    if (recovered && c.mounted) Navigator.pop(c, true);
                  },
                  child: const Text('PINを忘れたとき'),
                ),
              ),
            )
          : null,
    ),
  );
  if (ok) state.unlockManager();
  return ok;
}

/// 画面を開いた直後などに、店長の確認が済んでいなければ求める。
Future<bool> requireManager(BuildContext context, AppState state, {String title = '店長のPINを入れてください'}) async {
  if (!state.data.hasManagerPin) return true; // 打刻の機能をまだ使っていないあいだは、PINなしで使える
  if (state.managerUnlocked) return true;
  return verifyManager(context, state, title: title);
}

/// 引き継ぎコードで、店長のPINを決め直す。
Future<bool> recoverManagerPin(BuildContext context, AppState state) async {
  final ctrl = TextEditingController();
  String? error;
  final entered = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('引き継ぎコードを入れてください', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('最初にPINを決めたときに見せた、15文字のコードです（例：ABCDE-FGHJK-LMNPQ）。', style: TextStyle(fontSize: 13, height: 1.6)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              maxLength: 20,
              decoration: InputDecoration(labelText: '引き継ぎコード', counterText: '', errorText: error),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('やめる')),
          TextButton(
            onPressed: () async {
              final now = state.clock();
              late PinResult r;
              await state.update((d) => r = checkRecoveryCode(d, ctrl.text, now));
              if (r == PinResult.ok) {
                if (c.mounted) Navigator.pop(c, true);
              } else {
                setS(() => error = r == PinResult.locked ? lockMessage(state.data.mgrLockedUntil, now) : 'コードがちがいます。');
              }
            },
            child: const Text('確認する'),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  if (entered != true || !context.mounted) return false;
  return changeManagerPin(context, state, skipCurrent: true);
}

/// 店長のPINを変える。変えたあとの新しい引き継ぎコードを見せる。
Future<bool> changeManagerPin(BuildContext context, AppState state, {bool skipCurrent = false}) async {
  if (!skipCurrent && state.data.hasManagerPin) {
    final ok = await verifyManager(context, state, title: 'いまの店長のPINを入れてください', allowRecovery: false);
    if (!ok || !context.mounted) return false;
  }
  return setupManagerPin(context, state);
}

/// スタッフが自分のPINを決める（初めて打刻するとき）。成功なら true。
Future<bool> setStaffPinFlow(BuildContext context, AppState state, Staff s) async {
  final pin = await chooseNewPin(context, title: '${s.name}さんのPINを決めてください', subtitle: '打刻のたびに使う、4桁の番号です。他の人に教えないでください。');
  if (pin == null) return false;
  await state.update((_) => setStaffPin(s, pin));
  return true;
}

/// スタッフのPINを確かめる。成功なら true。
Future<bool> verifyStaffPin(BuildContext context, AppState state, Staff s) async {
  return _push(
    context,
    PinPage(
      title: '${s.name}さんのPINを入れてください',
      onSubmit: (pin) async {
        final now = state.clock();
        late PinResult r;
        await state.update((_) => r = checkStaffPin(s, pin, now));
        return switch (r) {
          PinResult.ok => null,
          PinResult.wrong => 'PINがちがいます。',
          PinResult.locked => lockMessage(s.pinLockedUntil, now),
        };
      },
      footer: const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('忘れたときは、店長に伝えてください。', style: TextStyle(fontSize: 12, color: C.muted)),
      ),
    ),
  );
}
