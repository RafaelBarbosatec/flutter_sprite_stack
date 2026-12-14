import 'package:flutter/material.dart';

import '../app_theme.dart';

/// Controls cheat sheet, shared by the screens that live outside the race.
Future<void> showHowToPlayDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: RaceColors.surface,
      title: const Text('Como jogar'),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ControlHint('W / ↑', 'Acelerar'),
          _ControlHint('S / ↓', 'Frear e dar ré'),
          _ControlHint('A D / ← →', 'Virar'),
          _ControlHint('Espaço', 'Freio de mão'),
          SizedBox(height: 12),
          Text(
            'No celular, use os botões na tela. Frear deixa marcas no '
            'asfalto e sair para a grama tira velocidade.',
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
}

class _ControlHint extends StatelessWidget {
  const _ControlHint(this.keys, this.action);

  final String keys;
  final String action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: const BoxDecoration(
              color: RaceColors.surfaceHigh,
              borderRadius: BorderRadius.all(Radius.circular(6)),
              border: Border.fromBorderSide(BorderSide(color: RaceColors.line)),
            ),
            child: Text(
              keys,
              style: const TextStyle(fontSize: 12, height: 1.2),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              action,
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}
