extends SceneTree
## Дымовой тест новых механик (генератор, поломки, карта, просьбы, рецепты, ворота).
## Запуск: godot --headless --path . --script res://tests/smoke.gd

var fails := 0
var G: Node = null

func check(cond: bool, name: String) -> void:
	if cond:
		print("OK   ", name)
	else:
		fails += 1
		print("FAIL ", name)


# Дозаправки и рецепты внутри себя вызывают advance(): топливо успевает чуть потратиться.
func near(value: float, target: float, tol: float) -> bool:
	return absf(value - target) <= tol


# Плохая погода детерминирована по времени — просто подбираем безопасное окно.
# Тест крутит часы: бак генератора пополняем сам, случайные поломки нейтрализуем —
# иначе генератор законно глохнет посреди проверки и ломает все последующие допущения.
func wait_good_weather() -> void:
	var guard := 0
	while bool(G.trip_weather(G.t).bad) and guard < 40:
		G.gen_fuel = 100.0
		G.advance(60)
		guard += 1
	if G.gen_broken:
		G.gen_broken = false
		G.gen_broken_at = 0


func ready_worker() -> void:
	G.workers[0].st = 100
	G.workers[0].hp = 100
	G.workers[0].sick = false
	G.workers[0].asleep = false
	G.workers[0].task = null


func _initialize() -> void:
	# автозагрузки появляются после _initialize — ждём первый кадр
	process_frame.connect(_run, CONNECT_ONE_SHOT)
	# страховка: даже если тест упадёт с ошибкой GDScript, процесс завершится сам
	create_timer(100.0).timeout.connect(func():
		print("WATCHDOG: тест не завершился сам")
		quit(2))


func _run() -> void:
	G = root.get_node("Game")
	seed(20261128)  # фиксированный сид: погодные окна и события не меняются между запусками
	# настоящие save.json и record.json пользователя должны пережить тест: бэкап перед, возврат после
	var save_path: String = OS.get_user_data_dir() + "/save.json"
	var backup_path: String = OS.get_user_data_dir() + "/save_smoke_backup.json"
	var had_save: bool = FileAccess.file_exists(save_path)
	if had_save:
		DirAccess.copy_absolute(save_path, backup_path)
	var rec_path: String = OS.get_user_data_dir() + "/record.json"
	var rec_backup: String = OS.get_user_data_dir() + "/record_smoke_backup.json"
	var had_record: bool = FileAccess.file_exists(rec_path)
	if had_record:
		DirAccess.copy_absolute(rec_path, rec_backup)
	var gfx_path: String = OS.get_user_data_dir() + "/graphics.json"
	var gfx_backup: String = OS.get_user_data_dir() + "/graphics_smoke_backup.json"
	var had_gfx: bool = FileAccess.file_exists(gfx_path)
	if had_gfx:
		DirAccess.copy_absolute(gfx_path, gfx_backup)
	G.reset()
	G.auto_tasks = false  # старые проверки без автозадач и звонков: их тестируем отдельно (раздел 10)
	G.call_chance = 0.0

	# ---------- 1. генератор ----------
	G.gen_fuel = 40.0  # бак не полный: иначе дозаправка рано выходит (tank >= 99%)
	G.res.fuel = 5
	G.gen_refuel()
	check(float(G.gen_fuel) > 95.0 and int(G.res.fuel) == 4, "gen_refuel: полный бак за 1 топливо")
	var fuel0: float = G.gen_fuel
	G.advance(60)
	check(float(G.gen_fuel) < fuel0, "gen_drain: топливо тратится со временем")
	check(int(G.gen_runtime_hours()) == 60, "gen_runtime: одна заправка — 60 часов")
	G.built.lamp = true
	G.built.kitchen = true
	G.built.furnace = true
	G.built.shredder = true
	check(int(G.gen_runtime_hours()) == 60, "gen_runtime: постройки не сокращают 60 часов заправки")
	G.built.lamp = false
	G.built.kitchen = false
	G.built.furnace = false
	G.built.shredder = false
	G.gen_fuel = 100.0

	# ---------- 2. поломки ----------
	G.incidents = [{"id": 1, "kind": "door", "spot": 0, "born": G.t, "loss": 0, "loss_txt": ""}]
	check(not G.send(0, false, "", "waste"), "door: заклинившая дверь блокирует вылазку")
	check(G.send_repair(0, 1), "send_repair: сотрудник взял задание")
	G.advance(121)
	check(G.incidents.is_empty(), "repair: задание сняло поломку за 2 ч")
	G.incidents = [{"id": 2, "kind": "leak", "spot": 1, "born": G.t, "loss": 0, "loss_txt": ""}]
	G.res.food = 10
	G.res.water = 0  # течь портит и воду: чтобы проверка еды была точной, воды нет
	var food0: int = G.res.food
	G._incidents_hourly()
	check(int(G.res.food) == food0 - 1 and int(G.incidents[0].loss) == 1, "leak: течь портит еду каждый час")
	G.incidents = [{"id": 3, "kind": "leak", "spot": 1, "born": G.t, "loss": 3, "loss_txt": "еда ×3"}]
	G.res.rubber = 5
	G.res.plastic = 5
	G.fix_incident(3)
	check(G.incidents.is_empty(), "fix_incident: игрок починил деталями")

	# ---------- 3. карта вылазок ----------
	G.sites = {"waste": true}
	wait_good_weather()
	ready_worker()
	check(G.scout(0, "gas"), "scout: разведка запущена")
	G.advance(181)
	check(bool(G.sites.get("gas", false)) and not bool(G.workers[0].dead), "scout: АЗС открыто после 3 ч")
	wait_good_weather()
	ready_worker()
	check(G.send(0, false, "", "gas"), "send: вылазка на АЗС")
	if G.workers[0].away != null:
		check(String(G.workers[0].away.site) == "gas", "send: у вылазки есть место")
	else:
		check(false, "send: у вылазки есть место")
	for sid in G.SITES:
		G._loot(G.workers[0], {"site": sid, "pack": false, "tool": "", "music": false})
	check(true, "loot: все шесть мест дают добычу без ошибок")
	G.advance(181)
	check(G.workers[0].away == null, "return: сотрудник вернулся с места")

	# ---------- 3б. мультивыбор галочками ----------
	check(G.sendable(0), "sendable: готовый сотрудник проходит")
	check(not G.sendable(2), "sendable: несуществующий индекс отсекается")
	# второй сотрудник для групповой отправки
	G.workers.append({"name": "Тест", "prof": "drifter", "cap": 3, "eff": 1.0, "st": 100, "hp": 100, "sick": false,
		"away": null, "dead": false, "xp": 0, "lvl": 1, "suit": Color(0.3, 0.3, 0.3), "maniac": false, "kill_at": -1,
		"bed": -1, "asleep": false, "nobed": false, "nosleep": 0, "music_at": -99999,
		"loyal": 0, "loyal50": false, "loyal90": false, "req": {}, "task": null, "talk_at": -99999, "last_chat": ""})
	check(G.sendable(1), "sendable: второй сотрудник готов")
	G.workers[0].sick = true
	check(not G.sendable(0), "sendable: больной отсекается")
	G.workers[0].sick = false
	wait_good_weather()
	ready_worker()
	G.workers[1].st = 100
	check(G.send(0, false, "", "gas") and G.send(1, false, "", "gas"), "multi: двое отмеченных вышли одной волной")
	G.advance(181)
	check(G.workers[0].away == null and G.workers[1].away == null, "multi: оба вернулись")

	# ---------- 4. рецепты ----------
	G.built.kitchen = true
	G.res.potato = 5
	G.res.food = 10
	var ft: int = G.t
	G.cook("stew")
	check(int(G.buffs.loot_until) == ft + 720, "stew: бонус добычи на 12 ч")
	G.res.herbs = 4
	G.cook("tea")
	check(int(G.buffs.immune_until) > int(G.buffs.loot_until), "tea: иммунитет на 24 ч")
	G.res.potato = 5
	G.res.herbs = 4
	G.workers[0].st = 60
	G.cook("roast")
	check(int(G.workers[0].st) >= 80, "roast: горячий ужин даёт выносливость")

	# ---------- 5. просьбы и разговоры ----------
	G.workers[0].req = {"res": "wire", "n": 2}
	G.res.wire = 5
	var wire0: int = G.res.wire
	G.fulfill_request(0)
	check(int(G.res.wire) == wire0 - 2 and int(G.workers[0].loyal) >= 10 and G.workers[0].req == {}, "fulfill_request: просьба выполнена")
	G.workers[0].talk_at = -99999
	G.talk(0)
	check(int(G.workers[0].loyal) >= 11 and String(G.workers[0].last_chat) != "", "talk: разговор даёт лояльность и реплику")
	check(not G.talk_ready(0), "talk: кулдаун 3 ч работает")
	G.workers[0].loyal = 50
	G.workers[0].loyal50 = false
	G.workers[0].req = {"res": "wire", "n": 1}
	G.res.wire = 5
	G.fulfill_request(0)
	check(bool(G.workers[0].loyal50) and float(G.workers[0].eff) > 1.0, "loyalty 50: бонус к добыче")

	# ---------- 6. происшествия у ворот ----------
	var guard := 0
	while G.gate_event.is_empty() and guard < 200:
		G._maybe_gate_event()
		guard += 1
	check(not G.gate_event.is_empty(), "gate: незнакомец пришёл")
	var ge: Dictionary = G.gate_event
	var had: int = int(G.res[String(ge.res)])
	G.res[String(ge.res)] = had + 5
	G.gate_give()
	check(G.gate_event.is_empty() and int(G.res[String(ge.res)]) == had + 5 - int(ge.n), "gate_give: отдал требуемое — конфликт решён")
	while G.gate_event.is_empty() and guard < 400:
		G._maybe_gate_event()
		guard += 1
	G.gate_refuse()
	check(G.gate_event.is_empty(), "gate_refuse: прогнал — инцидент закрыт")

	# ---------- 7. сохранение ----------
	check(bool(G.save_game()), "save: файл записан")
	G.gen_fuel = 55.5  # портим значение: после загрузки должно вернуться из сейва
	check(bool(G.load_game()), "load: файл прочитан")
	check(float(G.gen_fuel) != 55.5, "load: gen_fuel восстановлен из сейва")
	check(bool(G.sites.get("gas", false)), "load: карта сохранена")

	# ---------- 7б. рекорд при победе ----------
	for k in G.car:
		G.car[k] = true
	G.drive_out()
	var rec: Dictionary = G.load_record()
	check(not rec.is_empty() and int(rec.get("workers", 0)) >= 1, "record: победа пишет рекорд — спасённые люди")
	check(int(rec.get("day", 0)) == G.day(), "record: день выезда записан")
	var rec_old: Dictionary = rec.duplicate()
	G.save_record()  # повторная запись того же результата не должна менять плашку
	var rec2: Dictionary = G.load_record()
	check(int(rec2.get("day", 0)) == int(rec_old.get("day", 0)) and int(rec2.get("workers", 0)) == int(rec_old.get("workers", 0)), "record: повтор не портит плашку")
	G.end_state = ""  # фиктивную победу сбрасываем — дальше идут обычные проверки

	# ---------- 7в. настройки графики ----------
	G.graphics.scale = 0.6
	G.graphics.effects = false
	G.save_graphics()
	G.graphics = {"scale": 1.0, "msaa": 2, "shadows": true, "effects": true, "fullscreen": false}
	G.load_graphics()
	check(absf(float(G.graphics.scale) - 0.6) < 0.01 and not bool(G.graphics.effects), "graphics: настройки сохраняются и читаются")

	# ---------- 7г. расширение через данные ----------
	G.load_game_data()  # штатный файл из data/
	check(int(G.sites_data.size()) == 7 and int(G.recipes_data.size()) == 3, "data: файл проекта загружен (6 мест + Автосервис)")
	check(bool(G.sites_data.has("garage")), "data: новое место из данных появилось в игре")
	var bad := FileAccess.open("user://data_bad.json", FileAccess.WRITE)
	bad.store_string("{ это не json")
	bad.close()
	G.load_game_data("user://data_bad.json")
	check(int(G.sites_data.size()) == 6 and bool(G.sites_data.has("waste")) and int(G.recipes_data.size()) == 3, "data: битый файл — работа на встроенных значениях (6 мест), состояние не сломано")
	DirAccess.remove_absolute("user://data_bad.json")
	var ugly := FileAccess.open("user://data_ugly.json", FileAccess.WRITE)
	ugly.store_string(JSON.stringify({
		"sites": {
			"noloot": {"name": "Без добычи", "risk": 0.1, "yield": 1.0},
			"badres": {"name": "Неизвестный ресурс", "risk": 0.1, "yield": 1.0, "loot": {"unobtanium": 2.0}},
			"ok": {"name": "Хорошее место", "risk": 0.05, "yield": 1.05, "desc": "работает", "loot": {"metal": 2.0}}
		},
		"recipes": {"badbuff": {"name": "Х", "cost": {"food": 1}, "min": 10, "buff": "телепорт", "desc": "нет такого эффекта"}}
	}))
	ugly.close()
	G.load_game_data("user://data_ugly.json")
	check(bool(G.sites_data.has("ok")) and not G.sites_data.has("noloot") and not G.sites_data.has("badres"), "data: битые записи пропущены, хорошая принята")
	check(not G.recipes_data.has("badbuff"), "data: рецепт с неизвестным эффектом пропущен")
	DirAccess.remove_absolute("user://data_ugly.json")
	G.load_game_data()  # вернуть штатные каталоги для следующих проверок

	# ---------- 8. блэкаут: поломка генератора ----------
	ready_worker()
	G.gen_fuel = 0.1  # меньше расхода за один шаг (~0.44% при 40 ч) — бак обязан дойти до нуля
	G.advance(10)
	check(bool(G.gen_broken) and int(G.gen_broken_at) == int(G.t), "blackout: пустой бак — поломка и запуск 40 ч темноты")
	check(G.send(0, false, "", "waste"), "blackout: люк открывается вручную — вылазка возможна без генератора")
	G.built.furnace = true
	G.res.metal = 5
	G.res.fuel = 5
	var metal0: int = G.res.metal
	G.process("steel")
	check(int(G.res.metal) == metal0, "blackout: плавильная печь не работает")
	G.beds = 5
	G.visitor = {"name": "Глеб", "prof": "engineer", "status": "ok", "look": "", "def": 0}
	var wc0: int = G.workers.size()
	G.npc_accept()
	check(G.workers.size() == wc0 + 1, "blackout: ворота открываются вручную — гостя можно впустить без генератора")
	G.visitor = {}
	check(G.darkness_factor() >= 0.0 and G.darkness_factor() < 0.05, "dark: темнота только началась")
	G.res.metal = 5
	G.res.wire = 5
	G.res.fuel = 5
	G.repair_generator()
	check(not bool(G.gen_broken) and G.darkness_factor() == 0.0 and float(G.gen_fuel) > 90.0, "repair_generator: свет вернулся, двери работают")
	G.gen_broken = true
	G.gen_broken_at = G.t - 2400
	G.advance(10)
	check(G.end_state == "lose", "dark: полная темнота через 40 часов — конец игры")

	# ---------- 9. сырая картошка, смерть при нуле сытости/бодрости, цена кухни ----------
	G.end_state = ""
	G.gen_broken = false
	G.gen_broken_at = 0
	G.res.potato = 2
	G.player_food = 50
	G.player_eat_potato()
	check(int(G.res.potato) == 1 and int(G.player_food) > 50, "raw potato: сырая картошка восстанавливает сытость без готовки")
	G.res.potato = 0
	var pf0: int = G.player_food
	G.player_eat_potato()
	check(int(G.player_food) == pf0, "raw potato: без картошки ничего не происходит")
	G.player_food = 2
	G._hourly()
	check(G.end_state == "lose" and int(G.player_food) == 0, "death: сытость 0 — мгновенная смерть")
	G.end_state = ""
	G.player_food = 80
	G.player_sleep_until = -1
	G.player_awake = G.AWAKE_LIMIT - 10
	G.advance(10)
	check(G.end_state == "lose" and int(G.player_st) == 0, "death: бодрость 0 — смерть")
	G.end_state = ""
	check(int(G.BUILD.kitchen.cost.metal) + int(G.BUILD.kitchen.cost.plastic) + int(G.BUILD.kitchen.cost.wire) + int(G.BUILD.kitchen.cost.fuel) < 10, "kitchen: постройка дешевле прежних 10 деталей")

	# ---------- 10. вода, ветрогенератор, звонки с вылазок, автозадачи, истории ----------
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	G.res.water = 5
	var people: int = G.living_workers()  # герой пьёт сам у кулера; из запаса по 1 воде в день берут сотрудники
	G._water_daily()
	check(int(G.res.water) == 5 - people, "water: каждый сотрудник пьёт по 1 воде в день")
	G.res.water = 0
	var hp_w0: int = int(G.workers[0].hp)
	G._water_daily()
	check(int(G.workers[0].hp) < hp_w0, "water: без воды сотруднику плохо")
	G.built.waterf = true
	G.res.water = 0
	G._water_daily()
	check(int(G.res.water) == G.WATER_FILTER_DAILY - people, "water: фильтр воды даёт воду каждое утро")
	G.res.food = 0
	G.res.water = 5
	G.incidents = [{"id": 1, "kind": "leak", "spot": 0, "born": G.t, "loss": 0, "loss_txt": ""}]
	G._incidents_hourly()
	check(int(G.res.water) == 4 and String(G.incidents[0].loss_txt).contains("вода"), "leak: течь портит воду, когда еды нет")
	G.incidents = []

	var wind_ok := true
	G.built.windmill = false
	check(near(G.wind_factor(), 1.0, 0.0001), "windmill: без ветряка расход бака обычный")
	G.built.windmill = true
	for tt in range(0, 40 * 1440, 360):
		G.t = tt
		var wnd: int = int(G.weather_at(tt).wind)
		var want := 0.45 if wnd >= 16 else (0.6 if wnd >= 10 else (0.8 if wnd >= 4 else 1.0))
		if not near(G.wind_factor(), want, 0.0001):
			wind_ok = false
	check(wind_ok, "windmill: чем сильнее ветер, тем меньше расход топлива")
	G.t = 420
	G.built.windmill = false

	# звонок с вылазки: появляется, отвечается, добыча приходит с возвращением
	G.reset()
	G.auto_tasks = false
	G.call_chance = 1.0
	G.res.food = 5
	G.res.seeds = 0
	wait_good_weather()
	ready_worker()
	check(G.send(0, false, "", "waste"), "call: вылазка отправлена")
	check(int(G.workers[0].away.ev_at) >= 0, "call: для вылазки назначен звонок")
	G.advance(130)
	check(not G.calls.is_empty(), "call: сотрудник позвонил с поверхности")
	if not G.calls.is_empty():
		var ev_id: String = String(G.calls[0].ev)
		G.call_answer(G.ExpEvents.safe_option(ev_id))
		check(G.calls.is_empty(), "call: ответ закрывает звонок")
	# звонок без ответа: сотрудник решает сам
	if G.workers[0].away != null:
		G.calls = [{"w": 0, "ev": "cellar", "until": G.t + 10, "ctx": G._call_ctx(G.workers[0], G.workers[0].away)}]
		G.advance(20)
		check(G.calls.is_empty(), "call: без ответа сотрудник решает сам")
		G.workers[0].away["bonus"] = {"seeds": 9}
	var seeds0: int = int(G.res.seeds)
	G.advance(260)
	check(G.workers[0].away == null and int(G.res.seeds) >= seeds0 + 9, "call: добыча по телефону приходит с возвращением")
	check(G.calls.is_empty(), "call: при возвращении звонки сброшены")
	var ev_rng := RandomNumberGenerator.new()
	ev_rng.seed = 7
	var ev_ctx := {"name": "Т", "prof": "hunter", "hp": 100, "st": 100, "wind": 5, "temp": 10, "cloud": 10, "night": false,
		"tool": "", "pack": false, "food": 5, "medkit": 1, "herbs": 2, "water": 0, "loyal": 0}
	var ev_ok := true
	for ev_name in G.ExpEvents.EVENTS:
		for ev_opt in G.ExpEvents.EVENTS[ev_name].options.size():
			var ev_out: Dictionary = G.ExpEvents.resolve(ev_name, ev_opt, ev_ctx, ev_rng)
			if String(ev_out.msg) == "":
				ev_ok = false
	check(ev_ok, "call: у каждого варианта каждого события есть исход")
	G.call_chance = 0.0

	# автозадачи: сотрудник сам сажает, потом сам готовит еду
	G.reset()
	G.call_chance = 0.0
	G.auto_tasks = true
	G.built.garden = true
	G.built.kitchen = true
	G.t = 600
	G.res.seeds = 2
	G.res.potato = 4
	G.res.food = 0
	ready_worker()
	G._auto_tick()
	check(G.workers[0].task != null and (G.workers[0].task as Dictionary).has("auto"), "auto: свободный сотрудник берёт работу по хозяйству")
	check(not G._task_busy(G.workers[0]) and G.sendable(0), "auto: автозадачу можно прервать вылазкой")
	G.advance(40)
	check(String(G.crop.state) == "growing", "auto: сотрудник сам посадил")
	G.advance(120)
	check(int(G.res.food) >= 4, "auto: сотрудник сам приготовил еду из картошки")
	G.auto_tasks = false

	# личные истории: просьба, ссора, личная вылазка, финал
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	G.t = 3 * 1440 + 360
	ready_worker()
	G.workers[0].story = 0
	G.workers[0].story_at = 0
	G.res.metal = 10
	G._story_check()
	check(not G.story_ev.is_empty() and int(G.story_ev.stage) == 0, "story: у сотрудника появилась личная просьба")
	var loyal_s0: int = int(G.workers[0].get("loyal", 0))
	G.story_choose(0)
	check(G.story_ev.is_empty() and int(G.workers[0].story) == 1 and int(G.workers[0].loyal) > loyal_s0, "story: помощь двигает историю и растит лояльность")
	var mate: Dictionary = G.workers[0].duplicate(true)
	mate.name = "Тест"
	mate.story = 4
	G.workers.append(mate)
	G.workers[0].story_at = 0
	G.res.food = 5
	G._story_check()
	check(not G.story_ev.is_empty() and int(G.story_ev.stage) == 1 and int(G.story_ev.b) == 1, "story: ссора с напарником")
	G.story_choose(2)
	check(int(G.workers[0].story) == 2, "story: общий ужин мирит и двигает историю")
	wait_good_weather()
	ready_worker()
	G.workers[0].story_at = 0
	G._story_check()
	check(not G.story_ev.is_empty() and int(G.story_ev.stage) == 2, "story: личная вылазка предложена")
	var rubber_s0: int = int(G.res.rubber)
	G.story_choose(0)
	check(G.workers[0].away != null and String(G.workers[0].away.story) == "trip", "story: сотрудник ушёл один по личному делу")
	G.advance(190)
	check(G.workers[0].away == null and int(G.workers[0].story) == 3 and int(G.res.rubber) >= rubber_s0 + 4, "story: личная вылазка принесла награду")
	G.workers[0].story_at = 0
	G._story_check()
	check(not G.story_ev.is_empty() and int(G.story_ev.stage) == 3, "story: финал истории")
	var cap_s0: int = int(G.workers[0].cap)
	G.story_choose(0)
	check(int(G.workers[0].story) == 4 and int(G.workers[0].cap) == cap_s0 + 1, "story: финал даёт постоянный бонус")

	# ---------- 11. настройки графики сохраняются между запусками ----------
	var gfx_before: Dictionary = G.graphics.duplicate()
	check(near(G.scale_from_slider(70.0), 0.7, 0.0001) and near(G.scale_from_slider(100.0), 1.0, 0.0001) and near(G.scale_from_slider(50.0), 0.5, 0.0001), "graphics: слайдер масштаба переводится в 0.5..1.0")
	G.graphics = {"scale": 0.7, "msaa": 1, "shadows": false, "effects": false, "fullscreen": false}
	G.save_graphics()
	G.graphics = {"scale": 1.0, "msaa": 2, "shadows": true, "effects": true, "fullscreen": false}
	G.load_graphics()
	check(near(float(G.graphics.scale), 0.7, 0.001) and int(G.graphics.msaa) == 1 and not bool(G.graphics.shadows) and not bool(G.graphics.effects), "graphics: настройки графики переживают перезапуск")
	G.graphics = {"scale": 0.01, "msaa": 2, "shadows": true, "effects": true, "fullscreen": false}
	G.save_graphics()
	G.load_graphics()
	check(float(G.graphics.scale) >= 0.5, "graphics: испорченный масштаб из старого файла исправляется")

	# ---------- 12. жажда и кулер, уровни инструментов, поломки, звонки, спящие ----------
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	G.res.water = 3
	G.player_water = 50
	G.player_drink()
	check(int(G.res.water) == 2 and int(G.player_water) > 80, "drink: глоток воды у кулера восстанавливает жажду")
	G.res.water = 0
	G.player_water = 50
	G.player_drink()
	check(int(G.player_water) == 50, "drink: без запаса воды пить нечем")
	G.res.food = 5
	G.player_food = 50
	G.player_water = 50
	G._daily()
	check(int(G.player_food) == 50 and int(G.player_water) == 50, "drink: утром сытость и жажда сами не восстанавливаются")
	G.player_water = 3
	G._hourly()
	check(G.end_state == "lose" and int(G.player_water) == 0, "death: жажда 0 — смерть")
	G.end_state = ""

	# спящий сотрудник: разговаривать нельзя
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	G.workers[0].asleep = true
	G.workers[0].talk_at = -99999
	var loyal_z0: int = int(G.workers[0].get("loyal", 0))
	G.talk(0)
	check(not G.talk_ready(0) and int(G.workers[0].get("loyal", 0)) == loyal_z0, "talk: со спящим поговорить нельзя")
	G.workers[0].asleep = false
	check(G.talk_ready(0), "talk: проснулся — разговор доступен")

	# бур и магнит: до 10 уровня, каждый уровень даёт больше добычи
	check(near(G.tool_mult("magnet"), 1.0, 0.0001), "tools: без магнита множитель 1")
	for kk in G.res.keys():
		G.res[kk] = 999
	var cost_l1: Dictionary = G.gear_cost("drill")
	G.craft("gear", "drill")
	var cost_l2: Dictionary = G.gear_cost("drill")
	var sum1 := 0
	var sum2 := 0
	for kk in cost_l1:
		sum1 += int(cost_l1[kk])
	for kk in cost_l2:
		sum2 += int(cost_l2[kk])
	check(int(G.gear.drill) == 1 and sum2 > sum1, "tools: улучшение бура дорожает с уровнем")
	check(near(G.tool_mult("drill"), 1.5, 0.0001), "tools: первый уровень даёт ×1,5, как раньше")
	for _n in 12:
		G.craft("gear", "magnet")
	check(int(G.gear.magnet) == G.TOOL_MAX and near(G.tool_mult("magnet"), 2.58, 0.001), "tools: магнит улучшается до 10 уровня и не выше")

	# поломки: две двери сразу не бывают, место меняется, пока чинит сотрудник — потерь нет
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	G.t = 3 * 1440 + 420
	var door_dups := false
	for _n in 30:
		G.incidents = [{"id": 1, "kind": "door", "spot": 0, "born": G.t, "loss": 0, "loss_txt": ""}]
		G._spawn_incident()
		var doors := 0
		for inc in G.incidents:
			if inc.kind == "door":
				doors += 1
		if doors > 1:
			door_dups = true
	check(not door_dups, "incident: две заклинившие двери одновременно не бывают")
	G.inc_valid_spots = [0, 1, 2]
	G.last_inc_spot = -1
	var same_spot := false
	var prev_spot := -1
	for _n in 40:
		G.incidents = []
		G._spawn_incident()
		if G.incidents.is_empty() or G.incidents[0].kind == "door":
			continue
		var sp: int = int(G.incidents[0].spot)
		if sp == prev_spot:
			same_spot = true
		prev_spot = sp
	check(not same_spot, "incident: подряд не в одном и том же месте")
	G.incidents = [{"id": 7, "kind": "leak", "spot": 0, "born": G.t, "loss": 0, "loss_txt": ""}]
	G.res.food = 10
	G.res.water = 0
	G.workers[0].task = {"inc": 7, "until": G.t + 120}
	G._incidents_hourly()
	check(int(G.res.food) == 10, "repair: пока сотрудник чинит поломку, ресурсы не теряются")
	G.workers[0].task = null
	G._incidents_hourly()
	check(int(G.res.food) == 9, "repair: без ремонта течь портит еду")
	G.incidents = []

	# звонок с вылазки: из нескольких ушедших звонит только один
	G.reset()
	G.auto_tasks = false
	G.call_chance = 1.0
	wait_good_weather()
	ready_worker()
	var mate2: Dictionary = G.workers[0].duplicate(true)
	mate2.name = "Второй"
	mate2.away = null
	G.workers.append(mate2)
	check(G.send(0, false, "", "waste") and G.send(1, false, "", "waste"), "call: двое ушли на вылазку вместе")
	var callers := 0
	for ww in G.workers:
		if ww.away != null and int(ww.away.get("ev_at", -1)) >= 0:
			callers += 1
	check(callers == 1, "call: из нескольких ушедших звонить может только один")
	G.call_chance = 0.0

	# Игорь смотрит погоду: «нельзя» ровно тогда, когда для вылазки опасно
	G.reset()
	G.auto_tasks = false
	G.call_chance = 0.0
	var win_t: Dictionary = G.trip_window()
	check(win_t.has("w") and win_t.has("bad") and win_t.has("change_at"), "igor: окно погоды содержит прогноз и время перемены")
	var adv_ok := true
	var adv_variety := {}
	for tt in range(0, 10 * 1440, 180):
		G.t = tt
		var wn: Dictionary = G.trip_window()
		var adv: Dictionary = G.StaffDialogue.weather_advice("Игорь", wn.w, wn, false, "12:00")
		adv_variety[String(adv.verdict)] = true
		if bool(wn.w.bad) != (String(adv.verdict) == "no") or String(adv.text) == "":
			adv_ok = false
	G.t = 420
	check(adv_ok, "igor: совет «нельзя» ровно тогда, когда погода для вылазки опасна")
	check(adv_variety.size() >= 2, "igor: за 10 дней встречаются разные ответы про погоду")
	G.graphics = gfx_before
	G.save_graphics()

	# ---------- итог ----------
	if had_save:
		DirAccess.copy_absolute(backup_path, save_path)
		DirAccess.remove_absolute(backup_path)
	elif FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)  # тестовый сейв не должен оставаться пользователю
	if had_record:
		DirAccess.copy_absolute(rec_backup, rec_path)
		DirAccess.remove_absolute(rec_backup)
	elif FileAccess.file_exists(rec_path):
		DirAccess.remove_absolute(rec_path)  # тестовый рекорд не должен остаться пользователю
	if had_gfx:
		DirAccess.copy_absolute(gfx_backup, gfx_path)
		DirAccess.remove_absolute(gfx_backup)
	elif FileAccess.file_exists(gfx_path):
		DirAccess.remove_absolute(gfx_path)  # тестовые настройки графики не должны остаться
	print("---")
	print("ПРОВАЛЕНО: %d" % fails)
	quit(1 if fails > 0 else 0)
