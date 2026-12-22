import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/app/desktop_l10n.dart';
import 'package:klipa_player_windows/app/desktop_l10n_catalog.dart';
import 'package:klipa_player_windows/core/app_version.dart';

void main() {
  test('the catalogue covers every language with the same placeholders', () {
    expect([
      'en',
      ...catalogLanguages,
    ], unorderedEquals(desktopLocales.map((locale) => locale.code)));
    final placeholder = RegExp(r'\{\w+\}');
    Set<String> placeholders(String text) =>
        placeholder.allMatches(text).map((match) => match[0]!).toSet();
    translationCatalog.forEach((english, translations) {
      expect(translations, hasLength(catalogLanguages.length), reason: english);
      for (final translation in translations) {
        expect(translation.trim(), isNotEmpty, reason: english);
        expect(placeholders(translation), placeholders(english));
      }
    });
  });

  test('every text the interface asks for is in the catalogue', () {
    // Adjacent literals and conditionals both end up as literals inside the
    // call, so each literal of a call is looked up, joined or alone.
    final call = RegExp(r'\b_?tr\(\s*((?:[^()]|\([^()]*\))*)\)');
    final literal = RegExp(
      r"'((?:[^'\\]|\\.)*)'"
      '|'
      r'"((?:[^"\\]|\\.)*)"',
    );
    final missing = <String>{};
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      if (file.path.contains('desktop_l10n')) continue;
      for (final match in call.allMatches(file.readAsStringSync())) {
        final arguments = match[1]!.split(RegExp(r',\s*\{')).first;
        final texts = literal
            .allMatches(arguments)
            .map((text) => text[1] ?? text[2]!)
            .map((text) => text.replaceAll(r'\n', '\n'))
            .toList();
        if (translationCatalog.containsKey(texts.join())) continue;
        missing.addAll(texts.where((t) => !translationCatalog.containsKey(t)));
      }
    }
    expect(missing, isEmpty);
  });

  test('fills values and matches a message that carries a number', () {
    const spanish = DesktopStrings('es');
    expect(
      spanish.tr('Manage {name}', {'name': 'Casa'}),
      isNot(contains('{name}')),
    );
    expect(
      spanish.tr('The playlist server returned HTTP 403.'),
      allOf(contains('403'), isNot(startsWith('The playlist'))),
    );
    expect(spanish.tr('Not a known text.'), 'Not a known text.');
    expect(
      const DesktopStrings('en').tr('Imported {n} channels.', {'n': 3}),
      'Imported 3 channels.',
    );
  });

  test('the Store package declares and describes every language', () {
    final manifest = File(
      'packaging/windows/msix/AppxManifest.xml.in',
    ).readAsStringSync();
    final declared = RegExp(
      '<Resource Language="([a-z]+)-',
    ).allMatches(manifest).map((match) => match[1]!).toList();
    final listings = Directory('packaging/windows/store/listing')
        .listSync()
        .whereType<Directory>()
        .map((folder) => folder.uri.pathSegments.lastWhere((s) => s != ''));
    final languages = desktopLocales.map((locale) => locale.code);
    expect(declared, languages);
    expect(listings, unorderedEquals(languages));
  });

  test('the version shown and sent matches the package', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('\nversion: $klipaPlayerVersion+'));
  });
}
