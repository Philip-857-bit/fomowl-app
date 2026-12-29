import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'app_localizations.dart';

/// Flutter takes the first supported delegate per type. Keep Owllet's locale
/// even when a framework component has no translation in that language.
const owlletDelegates = <LocalizationsDelegate<dynamic>>[
  ...AppLocalizations.localizationsDelegates,
  _FrameworkFallback<MaterialLocalizations>(
    DefaultMaterialLocalizations.delegate,
  ),
  _FrameworkFallback<CupertinoLocalizations>(
    DefaultCupertinoLocalizations.delegate,
  ),
  _FrameworkFallback<WidgetsLocalizations>(
    DefaultWidgetsLocalizations.delegate,
  ),
];

class _FrameworkFallback<T> extends LocalizationsDelegate<T> {
  const _FrameworkFallback(this.delegate);
  final LocalizationsDelegate<T> delegate;
  @override
  bool isSupported(Locale locale) =>
      const {'ha', 'ig', 'yo'}.contains(locale.languageCode);
  @override
  Future<T> load(Locale locale) => delegate.load(const Locale('en'));
  @override
  bool shouldReload(_FrameworkFallback<T> old) => false;
}
