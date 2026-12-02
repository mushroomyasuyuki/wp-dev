import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../security.dart';
import 'common.dart';

/// 4桁のPINを入れる画面部品。4桁そろうと onSubmit を呼ぶ。
/// onSubmit が文字（エラーの説明）を返したら、表示して入力を空に戻す。null なら成功として、入力を止める。
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.title, this.subtitle, required this.onSubmit});
  final String title;
  final String? subtitle;
  final Future<String?> Function(String pin) onSubmit;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  String? _error;
  bool _busy = false;
  bool _done = false;

  Future<void> _press(String d) async {
    if (_busy || _done || _pin.length >= pinLength) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
    if (_pin.length == pinLength) {
      setState(() => _busy = true);
      final err = await widget.onSubmit(_pin);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (err == null) {
          _done = true;
        } else {
          _error = err;
          _pin = '';
        }
      });
    }
  }

  void _back() {
    if (_busy || _done || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.4)),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 6),
          Text(widget.subtitle!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: C.muted, height: 1.6)),
        ],
        const SizedBox(height: 20),
        Semantics(
          label: '入力した桁数 ${_pin.length}',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < pinLength; i++)
                Container(
                  width: 52,
                  height: 60,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _error != null ? C.bad : (i < _pin.length ? C.accent : const Color(0xFF9AA5B3)), width: 2),
                  ),
                  alignment: Alignment.center,
                  child: i < _pin.length ? const Icon(Icons.circle, size: 14, color: C.ink) : null,
                ),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: Center(
            child: _error == null ? null : Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: C.badText, fontSize: 13, height: 1.5)),
          ),
        ),
        const SizedBox(height: 4),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['', '0', '<'],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final k in row)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: SizedBox(
                      width: 84,
                      height: 60,
                      child: k.isEmpty
                          ? null
                          : (k == '<'
                              ? OutlinedButton(
                                  onPressed: _back,
                                  style: OutlinedButton.styleFrom(minimumSize: const Size(84, 60), foregroundColor: C.ink, side: const BorderSide(color: C.line)),
                                  child: const Icon(Icons.backspace_outlined, semanticLabel: '1文字消す'),
                                )
                              : OutlinedButton(
                                  onPressed: () => _press(k),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(84, 60),
                                    foregroundColor: C.ink,
                                    backgroundColor: Colors.white,
                                    side: const BorderSide(color: C.line),
                                    textStyle: const TextStyle(fontSize: 24, fontWeight: FontWeight.w500),
                                  ),
                                  child: Text(k),
                                )),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// PIN入力だけの全画面。成功したら true を返して閉じる。
class PinPage extends StatelessWidget {
  const PinPage({super.key, required this.title, this.subtitle, required this.onSubmit, this.footer});
  final String title;
  final String? subtitle;
  final Future<String?> Function(String pin) onSubmit;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PinPad(
                  title: title,
                  subtitle: subtitle,
                  onSubmit: (pin) async {
                    final err = await onSubmit(pin);
                    if (err == null && context.mounted) {
                      await Future<void>.delayed(const Duration(milliseconds: 150));
                      if (context.mounted) Navigator.pop(context, true);
                    }
                    return err;
                  },
                ),
                ?footer,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
