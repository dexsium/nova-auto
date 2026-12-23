part of 'map.dart';

String _duration(int seconds) {
  final h = seconds ~/ 3600, m = seconds ~/ 60 % 60;
  if (h > 0) return '$h ч $m мин';
  if (m > 0) return '$m мин ${seconds % 60} с';
  return '$seconds с';
}

String _when(String iso) =>
    stamp(DateTime.parse(iso).toLocal().toIso8601String());

class _DeviceTrips extends ConsumerStatefulWidget {
  const _DeviceTrips({super.key});
  @override
  ConsumerState<_DeviceTrips> createState() => _DeviceTripsState();
}

class _DeviceTripsState extends ConsumerState<_DeviceTrips> {
  int period = 0;
  DateTimeRange? range;
  final older = <Json>[];
  int? cursor;
  bool loading = false;
  String? opening;
  int? next(VehicleStateController c) =>
      older.isEmpty ? (c.remote?['next'] as int?) : cursor;
  Future<void> more(VehicleStateController c) async {
    final before = next(c), link = c.cloud;
    if (loading || before == null || link == null) return;
    setState(() => loading = true);
    try {
      final r = await link.history(before);
      if (!mounted || link != c.cloud) return;
      cursor = r['next'];
      older.addAll((r['trips'] as List).whereType<Json>().where(validTrip));
    } catch (_) {
      if (mounted) message(context, 'Не удалось получить предыдущие поездки.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(VehicleStateController c, Json row) async {
    final link = c.cloud;
    if (opening != null) return;
    setState(() => opening = row['start']);
    List<LatLng> points = [];
    String? warning;
    try {
      if (link != null) points = await link.route(row);
      if (points.length < 2) warning = 'Недостаточно точек маршрута.';
    } catch (_) {
      warning = 'Не удалось загрузить маршрут. Проверьте подключение.';
    }
    if (!mounted) return;
    setState(() => opening = null);
    if (link != c.cloud) return;
    final ends = points.isEmpty ? previewPoints(row) : points;
    final units = Units(c.d);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(_when(row['start']))),
          body: SafeArea(
            child: ListView(
              children: [
                if (points.length >= 2)
                  SizedBox(
                    height: math.max(
                      240,
                      MediaQuery.sizeOf(context).height * .42,
                    ),
                    child: _PositionMap(
                      position: points.first,
                      route: points,
                      updated: DateTime.parse(row['end']),
                    ),
                  ),
                if (warning != null)
                  ListTile(
                    leading: const Icon(Icons.route_outlined),
                    title: Text(warning),
                  ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: panel(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${units.distance(row['km'], digits: 1)}  ·  ${_duration(row['seconds'])}',
                          style: const TextStyle(color: cyan, fontSize: 21),
                        ),
                        const SizedBox(height: 10),
                        if (ends.isNotEmpty)
                          PlaceLabel(
                            ends.first,
                            'Отправление  ·  ${_when(row['start'])}',
                          )
                        else
                          Text("Отправление  ·  ${_when(row['start'])}"),
                        if (ends.length >= 2)
                          PlaceLabel(
                            ends.last,
                            'Прибытие  ·  ${_when(row['end'])}',
                          )
                        else
                          Text("Прибытие  ·  ${_when(row['end'])}"),
                        const Divider(height: 24),
                        _TripFacts(
                          [row],
                          units,
                          c.d['priceConfigured'] == true ? c.d['price'] : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget filters(DateTime today) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final (i, name) in [
          'Все',
          'Сегодня',
          'Вчера',
          'Неделя',
          'Месяц',
          'Период',
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(right: 7),
            child: ChoiceChip(
              label: Text(name),
              selected: i == period,
              onSelected: (_) async {
                if (i == 5) {
                  final value = await showDateRangePicker(
                    context: context,
                    initialDateRange: range,
                    firstDate: DateTime(2013),
                    lastDate: today,
                  );
                  if (!mounted || value == null) return;
                  range = value;
                }
                setState(() => period = i);
              },
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider), units = Units(c.d);
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime back(int n) => DateTime(today.year, today.month, today.day - n);
    final start = switch (period) {
      1 => today,
      2 => back(1),
      3 => back(6),
      4 => back(29),
      5 => range?.start,
      _ => null,
    };
    final end = switch (period) {
      0 => null,
      2 => back(1),
      5 => range?.end,
      _ => today,
    };
    final raw = <String, Json>{
      for (final row in [...older, ...(c.d['trips'] as List).whereType<Json>()])
        "${row['trip']}/${row['start']}": row,
    };
    final rows = filterTrips(raw.values.toList(), start, end);
    final hasMore = next(c) != null;
    return RefreshIndicator(
      onRefresh: () async {
        if (loading) return;
        await c.sync();
        if (mounted && c.cloudError == null) {
          setState(() {
            older.clear();
            cursor = null;
          });
        }
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        itemCount: rows.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                filters(today),
                if (period == 5)
                  Text(
                    '${stamp(start!.toIso8601String()).split(' ').first} — ${stamp(end!.toIso8601String()).split(' ').first}',
                  ),
                if (c.cloudError != null)
                  Text(c.cloudError!, style: const TextStyle(color: amber)),
                if (c.cloud == null && raw.isNotEmpty)
                  const Text(
                    'Сохранённые данные',
                    style: TextStyle(color: amber),
                  ),
                const SizedBox(height: 10),
                if (rows.isNotEmpty)
                  panel(
                    _TripFacts(
                      rows,
                      units,
                      c.d['priceConfigured'] == true ? c.d['price'] : null,
                      summary: true,
                    ),
                  )
                else
                  panel(
                    ListTile(
                      leading: const Icon(Icons.route_outlined, color: cyan),
                      title: Text(
                        raw.isEmpty
                            ? 'Нет истории поездок'
                            : 'За этот период поездок нет',
                      ),
                      subtitle: Text(
                        raw.isEmpty
                            ? 'Здесь появятся завершённые поездки с GPS вашего модуля после синхронизации с сервером.'
                            : 'Выберите другой период или обновите список.',
                      ),
                    ),
                  ),
                if (hasMore) ...[
                  const Text(
                    'Итоги по загруженным поездкам. На сервере есть другие записи.',
                    style: TextStyle(color: muted),
                  ),
                  TextButton(
                    onPressed: loading ? null : () => more(c),
                    child: Text(loading ? 'Загрузка…' : 'Загрузить ещё'),
                  ),
                ],
              ],
            );
          }
          if (index > rows.length) return const SizedBox(height: 16);
          final row = rows[index - 1], points = previewPoints(row);
          final from = _when(row['start']), until = _when(row['end']);
          final date = from.substring(0, 10) == until.substring(0, 10)
              ? until.substring(12)
              : until;
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: panel(
              InkWell(
                onTap: () => open(c, row),
                child: Row(
                  children: [
                    Container(
                      width: 76,
                      height: 72,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: points.length < 2
                          ? const Icon(Icons.route, color: muted)
                          : CustomPaint(painter: _RoutePreview(points)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$from – $date',
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                          Text(
                            "${units.distance(row['km'], digits: 1)}  ·  ${_duration(row['seconds'])}",
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            "Средняя ${units.speed(row['avg'])}  ·  Макс. ${units.speed(row['peak'])}",
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                          if (row['litres'] != null)
                            Text(
                              units.fuel(row['litres']),
                              style: const TextStyle(color: green),
                            ),
                        ],
                      ),
                    ),
                    if (opening == row['start'])
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      const Icon(Icons.chevron_right, color: muted),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TripFacts extends StatelessWidget {
  final List<Json> rows;
  final Units units;
  final num? price;
  final bool summary;
  const _TripFacts(this.rows, this.units, this.price, {this.summary = false});
  @override
  Widget build(BuildContext context) {
    final stats = TripStats(rows), cost = stats.cost(price);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summary)
          Text(
            '${units.distance(stats.km, digits: 1)}  ·  Поездок ${rows.length}',
            style: const TextStyle(
              color: cyan,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
        Text('В движении  ${_duration(stats.moving)}'),
        if (!summary) ...[
          Text(
            "Остановки  ${_duration((rows.first['stopped'] as num).round())}",
          ),
          Text("Средняя скорость  ${units.speed(rows.first['avg'])}"),
          Text("Максимум  ${units.speed(rows.first['peak'])}"),
        ],
        if (stats.litres != null) ...[
          Text(
            'Топливо  ${units.fuel(stats.litres)}  ·  ${units.consumption(stats.km, stats.litres)}',
          ),
          Text(
            cost == null
                ? 'Задайте цену литра в настройках'
                : 'Стоимость по текущей цене  ${decimal(cost)} ₽',
          ),
        ] else
          Text(
            summary
                ? 'Нет полных данных о расходе топлива'
                : 'Модуль не передал расход топлива',
            style: const TextStyle(color: muted),
          ),
      ],
    );
  }
}

class _RoutePreview extends CustomPainter {
  final List<LatLng> points;
  _RoutePreview(this.points);
  @override
  void paint(Canvas canvas, Size size) {
    final latitude = points.first.latitude, longitude = points.first.longitude;
    final xy = points
        .map(
          (p) => Offset(
            ((p.longitude - longitude + 540) % 360 - 180) *
                math.cos(latitude * math.pi / 180),
            latitude - p.latitude,
          ),
        )
        .toList();
    final xs = xy.map((p) => p.dx), ys = xy.map((p) => p.dy);
    final bounds = Rect.fromLTRB(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max),
      ys.reduce(math.max),
    );
    final scale = math.min(
      (size.width - 18) / math.max(bounds.width, 1e-8),
      (size.height - 18) / math.max(bounds.height, 1e-8),
    );
    final route = xy
        .map((p) => (p - bounds.center) * scale + size.center(Offset.zero))
        .toList();
    canvas.drawPath(
      ui.Path()..addPolygon(route, false),
      Paint()
        ..color = cyan
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(route.first, 4, Paint()..color = green);
    canvas.drawCircle(route.last, 4, Paint()..color = amber);
  }

  @override
  bool shouldRepaint(_RoutePreview old) => old.points != points;
}
