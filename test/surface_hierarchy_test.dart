import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/enums/button_enums.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/widgets/app_card.dart';
import 'package:salahly/src/shared/widgets/app_text_field.dart';
import 'package:salahly/src/shared/wrappers/screen_util_wrapper.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/theme/app_borders.dart';
import 'package:salahly/src/theme/color_schemes.dart';
import 'package:salahly/src/theme/theme.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_cubit.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_page.dart';
import 'package:salahly/src/ui/marketplace/jobs_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _brightnesses = [Brightness.light, Brightness.dark];
const _captureRoot = r'C:\Users\SENUC\AppData\Local\Temp\kilo';
const _captureDefine = String.fromEnvironment('SURFACE_CAPTURE_DIR');
final _captureDirectory =
    (_captureDefine.isNotEmpty
            ? _captureDefine
            : Platform.environment['SURFACE_CAPTURE_DIR'] ?? '')
        .trim();

ThemeData _theme(Brightness brightness) => brightness == Brightness.light
    ? buildLightTheme(primaryColorHex: '#0B132B')
    : buildDarkTheme(primaryColorHex: '#0B132B');

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

void _expectContrast(Color a, Color b, double minimum, String role) {
  final ratio = _contrast(a, b);
  expect(
    ratio,
    greaterThanOrEqualTo(minimum),
    reason: '$role: ${ratio.toStringAsFixed(3)}:1, required $minimum:1',
  );
}

Finder _key(String value) => find.byKey(ValueKey(value));

void _configureView(WidgetTester tester, Brightness brightness) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

Future<void> _pumpComponents(
  WidgetTester tester,
  Brightness brightness,
  Widget child, {
  GlobalKey? boundaryKey,
}) async {
  _configureView(tester, brightness);
  await tester.pumpWidget(
    ScreenUtilWrapper(
      builder: (_) => RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Material _material(WidgetTester tester, Finder parent) =>
    tester.widget<Material>(
      find.descendant(of: parent, matching: find.byType(Material)).first,
    );

void _expectInputBorder(InputBorder? border, Color color, double width) {
  expect(border, isA<OutlineInputBorder>());
  final outline = border! as OutlineInputBorder;
  expect(outline.borderRadius, AppBorders.input);
  expect(outline.borderSide, BorderSide(color: color, width: width));
}

void _expectInputPaint(
  WidgetTester tester,
  Finder field,
  ColorScheme colors, {
  bool focused = false,
  bool error = false,
}) {
  final decorator = tester.widget<InputDecorator>(
    find.descendant(of: field, matching: find.byType(InputDecorator)),
  );
  expect(decorator.isFocused, focused);
  expect(decorator.decoration.errorText, error ? 'Required' : isNull);
  expect(decorator.decoration.filled, isTrue);
  expect(decorator.decoration.fillColor, colors.surfaceContainerLow);
  final painter = find.descendant(
    of: field,
    matching: find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.foregroundPainter != null,
    ),
  );
  expect(painter, findsOneWidget);
  // Inspect actual paint without reaching into Flutter's private border tween.
  expect(
    painter,
    paints
      ..rrect(color: colors.surfaceContainerLow, style: PaintingStyle.fill)
      ..rrect(
        color: error
            ? colors.error
            : focused
            ? colors.secondary
            : colors.outline,
        strokeWidth: focused ? 2 : 1,
        style: PaintingStyle.stroke,
      ),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _TestTranslations extends AssetLoader {
  const _TestTranslations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

Future<void> _loadCaptureFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null || root.isEmpty) return;
  const textFonts = [
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
  ];
  for (final family in {
    'Roboto': textFonts,
    'MaterialIcons': ['materialicons-regular.otf'],
  }.entries) {
    final loader = FontLoader(family.key);
    var found = false;
    for (final name in family.value) {
      final file = File('$root/bin/cache/artifacts/material_fonts/$name');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.sublistView(file.readAsBytesSync())),
        );
        found = true;
      }
    }
    if (found) await loader.load();
  }
}

// Opt-in test-rendered previews, not device screenshots or golden baselines.
// The destination must already exist under the approved temp parent.
Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String name,
) async {
  if (_captureDirectory.isEmpty) return;
  await tester.runAsync(() async {
    final root = Directory(_captureRoot)
        .resolveSymbolicLinksSync()
        .toLowerCase();
    final destination = Directory(_captureDirectory).resolveSymbolicLinksSync();
    final normalized = destination.toLowerCase();
    if (normalized != root &&
        !normalized.startsWith('$root${Platform.pathSeparator}')) {
      throw StateError('SURFACE_CAPTURE_DIR must be inside $_captureRoot');
    }
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final output = File('$destination/surface-$name-390x844.png');
      await output.writeAsBytes(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      debugPrint('Test-rendered preview: ${output.path}');
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_captureDirectory.isNotEmpty) await _loadCaptureFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final brightness in _brightnesses) {
    final theme = _theme(brightness);
    final colors = theme.colorScheme;

    test('${brightness.name} separates canvas, card, field and snapshot', () {
      // These are visual hierarchy floors, not WCAG requirements for decoration.
      _expectContrast(
        colors.surface,
        colors.surfaceContainerLowest,
        1.2,
        '${brightness.name} canvas/card hierarchy',
      );
      _expectContrast(
        colors.surfaceContainerLowest,
        colors.surfaceContainerLow,
        1.15,
        '${brightness.name} card/field hierarchy',
      );
      expect(
        _contrast(
          colors.surfaceContainerLowest,
          colors.surfaceContainerHighest,
        ),
        greaterThan(
          _contrast(colors.surfaceContainerLowest, colors.surfaceContainerLow),
        ),
        reason:
            'Retained snapshots must not flatten to the editable inset tone.',
      );
      expect(
        colors.surfaceContainerLowest.computeLuminance(),
        greaterThan(colors.surface.computeLuminance()),
      );
    });

    test('${brightness.name} ordinary text and enabled inputs are legible', () {
      final surfaces = {
        'canvas': colors.surface,
        'card/chrome': colors.surfaceContainerLowest,
        'inset field': colors.surfaceContainerLow,
        'container': colors.surfaceContainer,
        'high container': colors.surfaceContainerHigh,
        'retained snapshot': colors.surfaceContainerHighest,
      };
      for (final surface in surfaces.entries) {
        expect(surface.value.a, 1, reason: '${surface.key} must be opaque.');
        for (final foreground in {
          'onSurface': colors.onSurface,
          'onSurfaceVariant': colors.onSurfaceVariant,
        }.entries) {
          expect(foreground.value.a, 1);
          _expectContrast(
            foreground.value,
            surface.value,
            4.5,
            '${brightness.name} ${foreground.key} on ${surface.key}',
          );
        }
      }
      _expectContrast(
        theme.inputDecorationTheme.enabledBorder!.borderSide.color,
        theme.inputDecorationTheme.fillColor!,
        3,
        '${brightness.name} enabled input boundary/field',
      );
    });

    test('${brightness.name} shared themes preserve roles and palette', () {
      expect(theme.useMaterial3, isTrue);
      expect(theme.scaffoldBackgroundColor, colors.surface);
      for (final fill in [
        theme.cardTheme.color,
        theme.appBarTheme.backgroundColor,
        theme.navigationBarTheme.backgroundColor,
        theme.dialogTheme.backgroundColor,
        theme.bottomSheetTheme.backgroundColor,
      ]) {
        expect(fill, colors.surfaceContainerLowest);
      }
      for (final tint in [
        theme.cardTheme.surfaceTintColor,
        theme.appBarTheme.surfaceTintColor,
        theme.navigationBarTheme.surfaceTintColor,
        theme.bottomSheetTheme.surfaceTintColor,
      ]) {
        expect(tint, Colors.transparent);
      }
      expect(
        theme.cardTheme.shape,
        RoundedRectangleBorder(
          borderRadius: AppBorders.card,
          side: BorderSide(color: colors.outlineVariant),
        ),
      );
      expect(
        theme.appBarTheme.shape,
        Border(bottom: BorderSide(color: colors.outlineVariant)),
      );
      final input = theme.inputDecorationTheme;
      expect(input.filled, isTrue);
      expect(input.fillColor, colors.surfaceContainerLow);
      _expectInputBorder(input.border, colors.outline, 1);
      _expectInputBorder(input.enabledBorder, colors.outline, 1);
      _expectInputBorder(input.disabledBorder, colors.outlineVariant, 1);
      _expectInputBorder(input.focusedBorder, colors.secondary, 2);
      _expectInputBorder(input.errorBorder, colors.error, 1);
      _expectInputBorder(input.focusedErrorBorder, colors.error, 2);
      for (final states in [
        <WidgetState>{},
        {WidgetState.focused},
      ]) {
        expect(
          theme.outlinedButtonTheme.style!.side!.resolve(states),
          BorderSide(color: colors.outline),
        );
        expect(
          theme.segmentedButtonTheme.style!.side!.resolve(states),
          BorderSide(color: colors.outline),
        );
        expect(
          theme.searchBarTheme.side!.resolve(states),
          BorderSide(color: colors.outline),
        );
        expect(
          theme.searchBarTheme.backgroundColor!.resolve(states),
          colors.surfaceContainerLow,
        );
      }
      expect(theme.chipTheme.side, BorderSide(color: colors.outlineVariant));
      expect(theme.chipTheme.backgroundColor, colors.surfaceContainerLow);
      expect(theme.chipTheme.selectedColor, colors.primaryContainer);
      expect(AppPalettes.ink, const Color(0xFF0B132B));
      expect(AppPalettes.amber, const Color(0xFFFEA619));
      expect(
        colors.primary,
        brightness == Brightness.light
            ? AppPalettes.ink
            : const Color(0xFFDDE6F8),
      );
      expect(
        colors.secondaryContainer,
        brightness == Brightness.light
            ? AppPalettes.amber
            : const Color(0xFF5C3A06),
      );
      final semantic = theme.extension<AppColorsExtension>()!;
      expect(
        semantic,
        brightness == Brightness.light ? AppPalettes.light : AppPalettes.dark,
      );
      expect(
        semantic.success,
        brightness == Brightness.light
            ? const Color(0xFF006C49)
            : const Color(0xFF79D6AC),
      );
      expect(colors.tertiary, semantic.success);
    });

    testWidgets(
      '${brightness.name} raw Card and AppCard share material surfaces',
      (tester) async {
        final boundary = GlobalKey();
        await _pumpComponents(
          tester,
          brightness,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${brightness.name.toUpperCase()} surface hierarchy',
                style: theme.textTheme.titleLarge,
              ),
              const Text('Test-rendered components / synthetic data'),
              const SizedBox(height: 16),
              const Text('Canvas / surface'),
              const Card(
                key: ValueKey('raw-card'),
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Raw Card / card + chrome'),
                ),
              ),
              const SizedBox(height: 16),
              AppCard(
                key: const ValueKey('app-card'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('AppCard / surfaceContainerLowest'),
                    const SizedBox(height: 16),
                    const AppTextField(
                      label: 'Inset text field',
                      initialValue: 'Sample washer',
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: 'washer',
                      decoration: const InputDecoration(
                        labelText: 'Native dropdown',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'washer',
                          child: Text('Washer'),
                        ),
                      ],
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              AppCard(
                key: const ValueKey('tinted-card'),
                color: colors.surfaceContainerHighest,
                child: const Text('Retained published snapshot / highest'),
              ),
              const SizedBox(height: 16),
              AppButton(
                label: 'Outlined control',
                variant: ButtonVariant.outline,
                onPressed: () {},
              ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  label: Text(
                    'Inset chip',
                    style: TextStyle(fontFamily: 'Roboto'),
                  ),
                ),
              ),
            ],
          ),
          boundaryKey: boundary,
        );
        final raw = _material(tester, _key('raw-card'));
        final app = _material(tester, _key('app-card'));
        final tinted = _material(tester, _key('tinted-card'));
        for (final material in [raw, app, tinted]) {
          expect(material.shape, theme.cardTheme.shape);
          expect(material.clipBehavior, Clip.antiAlias);
          expect(material.elevation, 0);
        }
        expect(raw.color, colors.surfaceContainerLowest);
        expect(app.color, raw.color);
        expect(tinted.color, colors.surfaceContainerHighest);
        expect(tinted.color, isNot(app.color));
        expect(tester.takeException(), isNull);
        await _capture(tester, boundary, 'components-${brightness.name}');
      },
    );

    testWidgets(
      '${brightness.name} text field and dropdown paint matching states',
      (tester) async {
        final form = GlobalKey<FormState>();
        final textFocus = FocusNode();
        final dropdownFocus = FocusNode();
        addTearDown(textFocus.dispose);
        addTearDown(dropdownFocus.dispose);
        await _pumpComponents(
          tester,
          brightness,
          AppCard(
            child: Form(
              key: form,
              child: Column(
                children: [
                  AppTextField(
                    key: const ValueKey('text-input'),
                    hint: 'Appliance name',
                    focusNode: textFocus,
                    validator: (value) =>
                        value == null || value.isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 24),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('native-dropdown'),
                    focusNode: dropdownFocus,
                    decoration: const InputDecoration(
                      hintText: 'Appliance type',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'washer', child: Text('Washer')),
                      DropdownMenuItem(value: 'ac', child: Text('AC')),
                    ],
                    onChanged: (_) {},
                    validator: (value) => value == null ? 'Required' : null,
                  ),
                ],
              ),
            ),
          ),
        );
        final text = _key('text-input');
        final dropdown = _key('native-dropdown');
        _expectInputPaint(tester, text, colors);
        _expectInputPaint(tester, dropdown, colors);
        textFocus.requestFocus();
        await tester.pumpAndSettle();
        _expectInputPaint(tester, text, colors, focused: true);
        _expectInputPaint(tester, dropdown, colors);
        dropdownFocus.requestFocus();
        await tester.pumpAndSettle();
        _expectInputPaint(tester, text, colors);
        _expectInputPaint(tester, dropdown, colors, focused: true);
        expect(form.currentState!.validate(), isFalse);
        await tester.pumpAndSettle();
        _expectInputPaint(tester, text, colors, error: true);
        _expectInputPaint(tester, dropdown, colors, focused: true, error: true);
        textFocus.requestFocus();
        await tester.pumpAndSettle();
        _expectInputPaint(tester, text, colors, focused: true, error: true);
        _expectInputPaint(tester, dropdown, colors, error: true);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${brightness.name} controls keep interactions across theme switches',
      (tester) async {
        var checked = false;
        var cardTaps = 0;
        var buttonTaps = 0;
        await _pumpComponents(
          tester,
          brightness,
          StatefulBuilder(
            builder: (context, setState) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppCard(
                  key: const ValueKey('tappable-card'),
                  onTap: () => setState(() => cardTaps++),
                  child: Text('Card taps: $cardTaps'),
                ),
                const SizedBox(height: 16),
                AppCard(
                  child: Column(
                    children: [
                      CheckboxListTile(
                        title: const Text('Synthetic option'),
                        value: checked,
                        onChanged: (value) => setState(() => checked = value!),
                      ),
                      const AppTextField(label: 'Draft name'),
                      AppButton(
                        key: const ValueKey('app-outline'),
                        label: 'Outline action',
                        variant: ButtonVariant.outline,
                        onPressed: () => setState(() => buttonTaps++),
                      ),
                      OutlinedButton(
                        key: const ValueKey('native-outline'),
                        onPressed: () {},
                        child: const Text('Native outline'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        await _tap(tester, _key('tappable-card'));
        await _tap(tester, find.byType(Checkbox));
        await _tap(tester, _key('app-outline'));
        await tester.enterText(
          find.byType(AppTextField),
          'Unsaved sample draft',
        );
        final fieldState = tester.state<FormFieldState<String>>(
          find.byType(TextFormField),
        );
        expect(fieldState.hasInteractedByUser, isTrue);
        for (final next in [
          if (brightness == Brightness.light)
            Brightness.dark
          else
            Brightness.light,
          brightness,
        ]) {
          tester.platformDispatcher.platformBrightnessTestValue = next;
          await tester.pumpAndSettle();
          final current = Theme.of(tester.element(find.byType(AppTextField)));
          expect(current.brightness, next);
          expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
          expect(cardTaps, 1);
          expect(buttonTaps, 1);
          expect(
            tester.state<FormFieldState<String>>(find.byType(TextFormField)),
            same(fieldState),
          );
          expect(fieldState.hasInteractedByUser, isTrue);
          expect(fieldState.value, 'Unsaved sample draft');
          expect(find.text('Unsaved sample draft'), findsOneWidget);
          expect(
            _material(tester, _key('tappable-card')).color,
            current.colorScheme.surfaceContainerLowest,
          );
          for (final key in ['app-outline', 'native-outline']) {
            final shape = _material(tester, _key(key)).shape! as OutlinedBorder;
            expect(shape.side, BorderSide(color: current.colorScheme.outline));
          }
        }
        await _tap(tester, _key('tappable-card'));
        await _tap(tester, find.byType(Checkbox));
        await _tap(tester, _key('app-outline'));
        await tester.enterText(find.byType(AppTextField), 'Still editable');
        expect(cardTaps, 2);
        expect(buttonTaps, 2);
        expect(checked, isFalse);
        expect(fieldState.value, 'Still editable');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'seeded app surface preview preserves the dirty appliance editor',
    (tester) async {
      _configureView(tester, Brightness.light);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('ar')],
            path: 'assets/translations',
            fallbackLocale: const Locale('en'),
            startLocale: const Locale('en'),
            saveLocale: false,
            assetLoader: const _TestTranslations(),
            child: StateWrapper(
              authRepository: DemoAuthRepository(),
              child: const App(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Try as customer'));
      final router = GoRouter.of(tester.element(find.byType(NavigationBar)));
      router.goNamed(AppRouteNames.jobs);
      await tester.pumpAndSettle();
      expect(find.byType(JobsPage), findsOneWidget);
      expect(find.textContaining('Sample:'), findsWidgets);
      for (final brightness in _brightnesses) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(find.byType(JobsPage))).brightness,
          brightness,
        );
        await _capture(tester, boundary, 'jobs-${brightness.name}');
      }

      router.goNamed(AppRouteNames.customerAppliances);
      await tester.pump();
      // Real demo repositories also complete stream-cancellation futures.
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      final cubit = tester
          .element(
            find.descendant(
              of: find.byType(CustomerAppliancesPage),
              matching: find.byType(ListView),
            ),
          )
          .read<CustomerAppliancesCubit>();
      expect(cubit.state.appliances, hasLength(4));
      await _tap(
        tester,
        _key('maintenance-edit-appliance-${cubit.state.appliances.first.id}'),
      );
      final label = _key('maintenance-appliance-label');
      final initial = cubit.state.initialDraft;
      await tester.enterText(label, 'Sample washer surface draft');
      FocusScope.of(tester.element(label)).unfocus();
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(
          find.ancestor(of: label, matching: find.byType(AppCard)),
        ),
      );
      await tester.pumpAndSettle();
      for (final brightness in _brightnesses) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        expect(
          tester.element(label).read<CustomerAppliancesCubit>(),
          same(cubit),
        );
        expect(Theme.of(tester.element(label)).brightness, brightness);
        expect(cubit.state.dirty, isTrue);
        expect(cubit.state.draft!.label, 'Sample washer surface draft');
        expect(cubit.state.initialDraft, initial);
        expect(
          tester
              .widget<TextField>(
                find.descendant(of: label, matching: find.byType(TextField)),
              )
              .controller!
              .text,
          'Sample washer surface draft',
        );
        await _capture(tester, boundary, 'appliance-editor-${brightness.name}');
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
