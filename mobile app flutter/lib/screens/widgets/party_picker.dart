import 'package:flutter/material.dart';

import '../../models/party.dart';

/// حوار اختيار طرف (مورد/عميل/معتمد) مع بحث فوري.
/// يُرجع Party المختار أو null عند الإلغاء.
class PartyPickerDialog extends StatefulWidget {
  final List<Party> parties;
  final String title;

  const PartyPickerDialog({
    super.key,
    required this.parties,
    this.title = 'اختر الطرف',
  });

  static Future<Party?> show(
    BuildContext context, {
    required List<Party> parties,
    String title = 'اختر الطرف',
  }) {
    return showDialog<Party>(
      context: context,
      builder: (_) => PartyPickerDialog(parties: parties, title: title),
    );
  }

  @override
  State<PartyPickerDialog> createState() => _PartyPickerDialogState();
}

class _PartyPickerDialogState extends State<PartyPickerDialog> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Party> get _filtered {
    final q = _query.trim();
    if (q.isEmpty) return widget.parties;
    return widget.parties
        .where((p) => p.name.contains(q) || (p.phone ?? '').contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: double.maxFinite,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'ابحث بالاسم أو الهاتف...',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('لا توجد نتائج'))
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final p = filtered[i];
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.15),
                            child: Text(
                              p.name.isNotEmpty ? p.name[0] : '؟',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          title: Text(p.name),
                          subtitle: Text(
                            '${p.typeLabel}${p.phone != null && p.phone!.isNotEmpty ? ' • ${p.phone}' : ''}',
                          ),
                          trailing: Text(
                            'الرصيد: ${p.balance.toStringAsFixed(2)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          onTap: () => Navigator.of(context).pop(p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إلغاء'),
        ),
      ],
    );
  }
}
