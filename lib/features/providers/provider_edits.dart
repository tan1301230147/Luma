import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../data.dart';

/// Incomplete fields belong to the editor only, never to a model request or export.
class ProviderEdits {
  ProviderEdits._(this.vault, this._entries, this._slot, this.base);

  final Vault vault;
  final Json _entries;
  String _slot;
  Gateway base;
  static const _file = 'provider_edits';

  static String _stamp(Gateway value, {bool sorted = true}) {
    final json = value.toJson()
      ..remove('recent')
      ..remove('favorites')
      ..remove('favoriteRanks')
      ..remove('model');
    if (sorted) json['models'] = [...value.ids]..sort();
    return sha256.convert(utf8.encode(jsonEncode(json))).toString();
  }

  static Future<ProviderEdits> open(
    Vault vault,
    Gateway base, {
    required bool adding,
  }) async {
    final data = await vault.read(_file);
    final entries = <String, dynamic>{...?data as Json?};
    final slot = adding ? 'new' : 'id:${base.id}';
    final entry = entries[slot];
    if (entry != null &&
        (entry is! Json ||
            !adding &&
                entry['stamp'] != _stamp(base) &&
                entry['stamp'] != _stamp(base, sorted: false))) {
      entries.remove(slot);
      await vault.save(_file, entries);
    }
    return ProviderEdits._(vault, entries, slot, base);
  }

  Json? get pending => _entries[_slot] as Json?;

  Gateway get initial {
    final draft = pending?['form'];
    if (draft is! Json) return base;
    final models = (draft['models'] as List?)?.toSet();
    final sameModels =
        _slot != 'new' &&
        models != null &&
        models.length == base.ids.length &&
        models.containsAll(base.ids);
    return Gateway.from({
      ...draft,
      if (sameModels) ...{
        'models': base.ids,
        'favorites': base.favorites,
        'favoriteRanks': base.favoriteRanks,
        'recent': base.recent,
      },
      if (_slot != 'new') 'id': base.id,
      'key': draft['key'] ?? base.key,
    });
  }

  Future<void> write(Json? fields, {Gateway? applied}) async {
    final entries = {..._entries}..remove(_slot);
    final next = applied ?? base;
    final slot = applied == null ? _slot : 'id:${next.id}';
    if (fields != null) entries[slot] = {...fields, 'stamp': _stamp(next)};
    if (fields != null || _entries.containsKey(_slot)) {
      await vault.save(_file, entries);
      _entries
        ..clear()
        ..addAll(entries);
    }
    base = next;
    _slot = slot;
  }

  static Future<void> remove(Vault vault, String id) async {
    final data = await vault.read(_file);
    if (data is Json && data.containsKey('id:$id')) {
      await vault.save(_file, {...data}..remove('id:$id'));
    }
  }
}
