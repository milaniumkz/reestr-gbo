import 'package:flutter/material.dart';
import '../l10n/app_language.dart';

enum InspectionDestination { draft, quality }

Future<InspectionDestination?> chooseInspectionDestination(
  BuildContext context,
) => showDialog<InspectionDestination>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(tr(context, 'Куда сохранить инспекцию?')),
    content: Text(
      tr(
        context,
        'Черновик можно дополнить позже. В отдел качества отправится заполненная инспекция.',
      ),
    ),
    actions: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.save_outlined),
            label: Text(tr(context, 'Сохранить в черновики')),
            onPressed: () =>
                Navigator.pop(context, InspectionDestination.draft),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.send_outlined),
            label: Text(tr(context, 'Отправить в отдел качества')),
            onPressed: () =>
                Navigator.pop(context, InspectionDestination.quality),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr(context, 'Продолжить заполнение')),
          ),
        ],
      ),
    ],
  ),
);
