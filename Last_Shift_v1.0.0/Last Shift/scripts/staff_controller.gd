@tool
class_name StaffController
extends RefCounted
## Сотрудники и гости: появление, ходьба, прогулки.

const M := preload("res://scripts/models.gd")
var host: BunkerWorld
var wtw: Array = []          # текущая ходьба каждого сотрудника (Tween)
var wnodes: Array = []
var anim: Array = []
var visitor_node: Node3D = null
var trader_node: Node3D = null  # торговец у ворот: внутрь не заходит
var trader_lbl: Label3D = null
var _trader_walking := false
const TRADER_DIST := 2.4  # ближе гостя (3,2 м): стоят на одной линии с окном и не сливаются
var stranger_node: Node3D = null  # незнакомец из ночного происшествия у ворот
var stranger_lbl: Label3D = null
var _extras: Array = []  # ушедшие гости: анимируем, пока уходят
var visitor_lbl: Label3D = null
var wander_cd: Array = []
var work_key: Array = []   # какую задачу сотрудник выполняет у места ("" — никакую)
var work_st: Array = []    # 0 — нет, 1 — идёт к месту работы, 2 — работает
var work_look: Array = []  # куда смотреть во время работы
# вступительная прогулка напарника в первый день (осмотр бункера)
var tour_active := false
var tour_lbl: Label3D = null

func _init(h: BunkerWorld) -> void:
	host = h


func sync_workers() -> void:
	while wnodes.size() < Game.workers.size():
		var i := wnodes.size()
		var w: Dictionary = Game.workers[i]
		var n := M.character(w.suit, Color(0.95, 0.8, 0.2))
		n.position = WorldConfig.IDLE_SPOTS[i]
		host.add_child(n)
		wnodes.append(n)
	while anim.size() < Game.workers.size():
		anim.append(false)
	while wander_cd.size() < Game.workers.size():
		wander_cd.append(randf_range(8.0, 40.0))
	while work_key.size() < Game.workers.size():
		work_key.append("")
		work_st.append(0)
		work_look.append(Vector3.ZERO)
	for i in wnodes.size():
		if not anim[i]:
			var w: Dictionary = Game.workers[i]
			var show: bool = (not w.dead) and w.away == null
			# ставим на место только при появлении: иначе после прогулки выживший «прыгал» обратно
			if show and not wnodes[i].visible:
				wnodes[i].position = WorldConfig.IDLE_SPOTS[i]
				wnodes[i].rotation = Vector3.ZERO
			wnodes[i].visible = show
	for i in wnodes.size():
		_ensure_talk(i)
	sync_trader()
	sync_stranger()
	maybe_start_tour()


# Сотрудник кликабелен: разговор (история, просьбы, лояльность)
func _ensure_talk(i: int) -> void:
	var n: Node3D = wnodes[i]
	if n.has_meta("act"):
		return
	n.set_meta("act", "talk:%d" % i)
	n.set_meta("hint", "Поговорить с %s." % Game.workers[i].name)
	n.set_meta("stand", n.position)
	n.set_meta("size", Vector3(0.9, 1.9, 0.6))
	# у принятого гостя уже висит подпись у ворот — убираем, чтобы имя не писалось дважды
	for ch in n.get_children():
		if ch is Label3D:
			ch.queue_free()
	var l := Label3D.new()
	l.text = String(Game.workers[i].name)
	l.font_size = 30
	l.pixel_size = 0.01
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 8
	l.modulate = Color(1, 1, 1, 0.85)
	l.position = Vector3(0, 1.8, 0)
	n.add_child(l)
	n.set_meta("label", l)
	host.interactables.append(n)


func on_npc_arrived(npc_name: String, status: String) -> void:
	Snd.play("knock")
	if visitor_node != null:
		visitor_node.queue_free()
	var d: Dictionary = Game.NPC_DEFS[Game.visitor.def]
	var n := M.character(d.suit, Color(0.95, 0.8, 0.2))
	var gb: Vector3 = (host.gates.door_body as Node3D).global_position
	var ow := host.gates.outward()
	# окно смещено на 0.5 м по локальной оси X ворот — гость встаёт ровно напротив него
	var lx := ((host.gates.door_body as Node3D).global_transform.basis.x as Vector3).normalized() * 0.5
	# гость стоит СНАРУЖИ ворот напротив смотрового окна, лицом к бункеру
	var spawn := Vector3(gb.x, WorldConfig.H, gb.z) + ow * 3.2
	spawn.y = host.gates.stair_spawn_y(spawn)
	n.position = spawn + lx
	n.rotation.y = atan2(ow.x, ow.z)
	host.add_child(n)
	var l := Label3D.new()
	l.text = npc_name
	l.font_size = 36
	l.pixel_size = 0.01
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 10
	l.modulate = Color(1, 1, 1, 1)
	l.position = Vector3(0, 1.55, 0)
	n.add_child(l)
	visitor_lbl = l
	visitor_node = n
	# приметы гостя — тоже 3D-модели
	if status == "maniac":
		M.prop(n, "нож")
	if status == "sick":
		M.prop(n, "насморк")
	if host.ui != null:
		host.ui.toast("Стук в ворота! Кликните по воротам и посмотрите в окно.")


func on_npc_done(accepted: bool) -> void:
	var n := visitor_node
	visitor_node = null
	if accepted and visitor_lbl != null and is_instance_valid(visitor_lbl):
		visitor_lbl.queue_free()  # дальше имя покажет подпись сотрудника
	visitor_lbl = null
	if host.ui != null:
		host.ui.hide_npc_bar()
	labels_visible(true)
	if accepted and n != null:
		host.gates.gate_move(true)
		wnodes.append(n)
		anim.append(true)
		var idx := wnodes.size() - 1
		# путь внутрь строим от текущих ворот (где бы их ни поставил редактор)
		var gb: Vector3 = (host.gates.door_body as Node3D).global_position
		var ow := host.gates.outward()
		var under: Vector3 = Vector3(gb.x, WorldConfig.H, gb.z)
		var inside: Vector3 = under - ow * 1.5
		var lxi := Vector3.ZERO
		if host.gates.door_body != null and is_instance_valid(host.gates.door_body):
			lxi = ((host.gates.door_body as Node3D).global_transform.basis.x as Vector3).normalized() * 0.5
		var p0 := under + ow * 3.2 + lxi
		p0.y = host.gates.stair_spawn_y(p0)
		var pts: Array = [p0, under, inside]
		pts.append_array(host.nav.path(inside, WorldConfig.IDLE_SPOTS[idx]))
		var seq := host.create_tween()
		seq.tween_interval(1.4)
		seq.tween_callback(func():
			_walk_tween(n, pts, 6.5).finished.connect(_npc_in_done.bind(idx)))
	elif n != null:
		var gbr: Vector3 = (host.gates.door_body as Node3D).global_position
		var owr := host.gates.outward()
		_extras.append(n)
		_walk_tween(n, [Vector3(gbr.x, WorldConfig.H, gbr.z) + owr * 6.0], 7.0).finished.connect(n.queue_free)
	if host.gates.door_cinematic:
		host.camera.restore_cam()
		host.gates.door_cinematic = false
		Game.cinematic = false


# ---------- торговец: приходит к воротам, стоит снаружи и уходит; внутрь не заходит ----------
func _trader_point(dist: float) -> Vector3:
	var gb: Vector3 = (host.gates.door_body as Node3D).global_position
	var ow := host.gates.outward()
	var lx := ((host.gates.door_body as Node3D).global_transform.basis.x as Vector3).normalized()
	var p := Vector3(gb.x, WorldConfig.H, gb.z) + ow * dist + lx * 0.5  # напротив смотрового окна (оно смещено на 0,5 м), иначе в окне его не видно
	p.y = host.gates.stair_spawn_y(p)
	return p


func sync_trader() -> void:
	if host.gates.door_body == null or not is_instance_valid(host.gates.door_body):
		return
	var has: bool = not Game.trader.is_empty()
	var present: bool = trader_node != null and is_instance_valid(trader_node)
	if has and not present:
		_trader_arrive()
	elif not has and present:
		_trader_leave()


func _trader_arrive() -> void:
	var n := M.character(Color(0.32, 0.28, 0.4), Color(0.95, 0.8, 0.2))
	var ow := host.gates.outward()
	n.rotation.y = atan2(ow.x, ow.z)
	host.add_child(n)
	var l := Label3D.new()
	l.text = "Торговец"
	l.font_size = 36
	l.pixel_size = 0.01
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 10
	l.position = Vector3(0, 1.55, 0)
	n.add_child(l)
	trader_node = n
	trader_lbl = l
	var spot := _trader_point(TRADER_DIST)
	# только что пришёл — идёт к воротам; торговец из сохранения уже стоит на месте
	if int(Game.trader.until) - Game.t > Game.TRADER_STAY - 30:
		n.position = _trader_point(14.0)
		_trader_walking = true
		Snd.play("knock")
		_walk_tween(n, [_trader_point(8.0), spot], 4.5).finished.connect(func(): _trader_walking = false)
		if host.ui != null:
			host.ui.toast("К воротам пришёл торговец. Кликните по воротам и посмотрите в окно.")
	else:
		n.position = spot


func _trader_leave() -> void:
	var n := trader_node
	trader_node = null
	trader_lbl = null
	_trader_walking = false
	if n == null or not is_instance_valid(n):
		return
	_extras.append(n)
	_walk_tween(n, [_trader_point(8.0), _trader_point(14.0)], 4.5).finished.connect(n.queue_free)


# ---------- незнакомец у ворот: ночное происшествие, требует припасы ----------
func _stranger_point(dist: float) -> Vector3:
	var gb: Vector3 = (host.gates.door_body as Node3D).global_position
	var ow := host.gates.outward()
	var lx := ((host.gates.door_body as Node3D).global_transform.basis.x as Vector3).normalized()
	var p := Vector3(gb.x, WorldConfig.H, gb.z) + ow * dist + lx * 0.5  # напротив смотрового окна (оно смещено на 0,5 м), иначе в окне его не видно
	p.y = host.gates.stair_spawn_y(p)
	return p


func sync_stranger() -> void:
	if host.gates.door_body == null or not is_instance_valid(host.gates.door_body):
		return
	var has: bool = not Game.gate_event.is_empty()
	var present: bool = stranger_node != null and is_instance_valid(stranger_node)
	if has and not present:
		_stranger_arrive()
	elif not has and present:
		_stranger_leave()


func _stranger_arrive() -> void:
	var n := M.character(Color(0.42, 0.3, 0.26), Color(0.9, 0.75, 0.3))
	var ow := host.gates.outward()
	n.rotation.y = atan2(ow.x, ow.z)
	host.add_child(n)
	var l := Label3D.new()
	l.text = "Незнакомец"
	l.font_size = 36
	l.pixel_size = 0.01
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 10
	l.modulate = Color(1, 0.85, 0.75, 1)
	l.position = Vector3(0, 1.55, 0)
	n.add_child(l)
	stranger_node = n
	stranger_lbl = l
	var spot := _stranger_point(2.4)
	# только пришёл — идёт к воротам; незнакомец из сохранения уже стоит на месте
	if int(Game.gate_event.until) - Game.t > Game.GATE_WAIT - 30:
		n.position = _stranger_point(12.0)
		Snd.play("knock")
		_walk_tween(n, [_stranger_point(7.0), spot], 5.5)
		if host.ui != null:
			host.ui.toast("Стук в ворота ночью! Кликните по воротам и посмотрите в окно.")
	else:
		n.position = spot


func _stranger_leave() -> void:
	var n := stranger_node
	stranger_node = null
	stranger_lbl = null
	if n == null or not is_instance_valid(n):
		return
	_extras.append(n)
	_walk_tween(n, [_stranger_point(7.0), _stranger_point(12.0)], 5.5).finished.connect(n.queue_free)


# Игрок отошёл от окна, ничего не решив: гость ждёт у ворот, пока не истечёт время ожидания
func on_npc_wait() -> void:
	if host.ui != null:
		host.ui.hide_npc_bar()
	labels_visible(true)
	if host.gates.door_cinematic:
		host.camera.restore_cam()
		host.gates.door_cinematic = false
		Game.cinematic = false


func _npc_in_done(i: int) -> void:
	anim[i] = false
	host.gates.gate_move(false)


func wander_done(i: int) -> void:
	anim[i] = false


func _walk_tween(node: Node3D, pts: Array, speed: float) -> Tween:
	var tw := host.create_tween()
	var cur: Vector3 = node.position
	var cur_ang := node.rotation.y
	for p in pts:
		var a: Vector3 = cur
		var b: Vector3 = p
		if absf(b.x - a.x) + absf(b.z - a.z) > 0.001:
			# поворот по кратчайшей дуге и одновременно с шагом, без остановки на каждой точке
			var ang := atan2(-(b.x - a.x), -(b.z - a.z))
			ang = cur_ang + wrapf(ang - cur_ang, -PI, PI)
			cur_ang = ang
			tw.tween_property(node, "rotation:y", ang, 0.15)
			tw.parallel().tween_property(node, "position", b, maxf(a.distance_to(b) / speed, 0.15))
		else:
			tw.tween_property(node, "position", b, 0.05)
		cur = b
	return tw


func kill_walk(i: int) -> void:
	while wtw.size() <= i:
		wtw.append(null)
	if wtw[i] != null and (wtw[i] as Tween).is_valid():
		(wtw[i] as Tween).kill()
	wtw[i] = null


# ходьба сотрудника i: старая ходьба (прогулка, вход, выход) обрывается
func walk_w(i: int, pts: Array, speed: float) -> Tween:
	kill_walk(i)
	var tw := _walk_tween(wnodes[i], pts, speed)
	tw.tween_interval(0.01)
	wtw[i] = tw
	return tw


func on_left(i: int) -> void:
	if i == 0 and tour_active:
		_tour_finish()  # напарника отправили на вылазку — вступительный осмотр отменяется
	kill_walk(i)
	anim[i] = true
	var n: Node3D = wnodes[i]
	n.rotation.x = 0.0
	n.rotation.z = 0.0
	if not n.visible:
		n.position = WorldConfig.IDLE_SPOTS[i]
		n.visible = true
	host.gates.hatch_hold(i)
	var start: Vector3 = n.position
	# выход через дверь для людей и вверх по лестнице (северная полоса въезда);
	# если сотрудник ещё не дошёл до бункера с прошлой вылазки — разворачиваем его с того места, где он стоит
	var pts: Array = []
	if start.x > -13.5:
		pts = host.nav.path(start, Vector3(-13, WorldConfig.H, 0))
		pts.append(Vector3(-14, WorldConfig.H, -2.75))
	for rp in [Vector3(-26, 0.9, -2.75), Vector3(-30, 0.9, -2.75)]:
		if rp.x < start.x - 0.05:
			pts.append(rp)
	walk_w(i, pts, 7.0).finished.connect(_out_done.bind(i))


func _out_done(i: int) -> void:
	wnodes[i].visible = false
	anim[i] = false
	host.gates.hatch_drop(i)


func on_back(i: int, ok: bool) -> void:
	if not ok:
		host.gates.hatch_acquire()
		host.get_tree().create_timer(3.0).timeout.connect(host.gates.hatch_release)
		return
	kill_walk(i)
	host.gates.hatch_hold(i)
	anim[i] = true
	var n: Node3D = wnodes[i]
	n.rotation.x = 0.0
	n.rotation.z = 0.0
	n.visible = true
	n.position = Vector3(-30, 0.9, -2.75)
	var pts: Array = [Vector3(-26, 0.9, -2.75), Vector3(-14, WorldConfig.H, -2.75)]
	pts.append_array(host.nav.path(Vector3(-13, WorldConfig.H, 0), WorldConfig.IDLE_SPOTS[i]))
	walk_w(i, pts, 7.0).finished.connect(_in_done.bind(i))


func _in_done(i: int) -> void:
	anim[i] = false
	host.gates.hatch_drop(i)
	host._on_changed()


func labels_visible(v: bool) -> void:
	for n in host.interactables:
		if n.has_meta("label"):
			(n.get_meta("label") as Label3D).visible = v
	if visitor_lbl != null and is_instance_valid(visitor_lbl):
		visitor_lbl.visible = v
	if trader_lbl != null and is_instance_valid(trader_lbl):
		trader_lbl.visible = v
	if stranger_lbl != null and is_instance_valid(stranger_lbl):
		stranger_lbl.visible = v


# ---------- работа: сотрудник идёт к месту, работает, возвращается ----------
# Что и где он делает, определяется задачей Game: ремонт поломки — у самого места поломки,
# автозадачи — у грядки или кухни.
func _work_target(tk: Dictionary) -> Dictionary:
	if tk.has("inc"):
		var idx: int = Game._inc_index(int(tk.inc))
		if idx < 0:
			return {}
		var sp: Dictionary = IncidentController.spot_data(Game.incidents[idx])
		var st: Vector2 = sp.stand
		var pos: Vector3 = sp.pos
		return {"stand": Vector3(st.x, WorldConfig.H, st.y), "look": Vector3(pos.x, WorldConfig.H, pos.z)}
	var sid := "garden" if (String(tk.get("auto", "")) == "plant" or String(tk.get("auto", "")) == "harvest") else "kitchen"
	for d in StationController.STATIONS:
		if d.id == sid:
			var sp3: Vector3 = d.stand
			var pp: Vector3 = d.pos
			return {"stand": Vector3(sp3.x, WorldConfig.H, sp3.z), "look": Vector3(pp.x, WorldConfig.H, pp.z)}
	return {}


func _work_sync(i: int) -> void:
	if i >= Game.workers.size() or i >= work_key.size():
		return
	var tk: Variant = Game.workers[i].get("task", null)
	var key := ""
	if tk is Dictionary:
		key = ("inc:%d" % int(tk.inc)) if (tk as Dictionary).has("inc") else ("auto:%s:%d" % [String(tk.get("auto", "")), int(tk.until)])
	if key == String(work_key[i]):
		return
	if key != "":
		_work_start(i, tk, key)
	else:
		_work_end(i)


func _work_start(i: int, tk: Dictionary, key: String) -> void:
	work_key[i] = key
	var w: Dictionary = Game.workers[i]
	if w.dead or w.away != null or w.get("asleep", false):
		work_st[i] = 0
		return
	var tgt: Dictionary = _work_target(tk)
	if tgt.is_empty():
		work_st[i] = 0
		return
	if i == 0 and tour_active:
		_tour_finish()  # вступительный осмотр уступает работе
	kill_walk(i)
	var n: Node3D = wnodes[i]
	n.rotation.x = 0.0
	n.rotation.z = 0.0
	n.visible = true
	anim[i] = true  # пока работает, не гуляет и не идёт спать
	work_look[i] = tgt.look
	var stand: Vector3 = tgt.stand
	if n.position.distance_to(stand) < 0.4:
		work_st[i] = 1
		_work_arrived(i, key)
		return
	var pts: Array = host.nav.path(n.position, stand)
	if pts.is_empty():
		pts = [stand]
	work_st[i] = 1
	walk_w(i, pts, 5.5).finished.connect(_work_arrived.bind(i, key))


func _work_arrived(i: int, key: String) -> void:
	if i >= work_key.size() or String(work_key[i]) != key or int(work_st[i]) != 1:
		return  # задачу уже сняли или заменили
	work_st[i] = 2
	var n: Node3D = wnodes[i]
	var look: Vector3 = work_look[i]
	if absf(look.x - n.position.x) + absf(look.z - n.position.z) > 0.01:
		n.rotation.y = atan2(-(look.x - n.position.x), -(look.z - n.position.z))  # лицом к поломке / станции


func _work_end(i: int) -> void:
	work_key[i] = ""
	var was := int(work_st[i])
	work_st[i] = 0
	if was == 0:
		return
	var w: Dictionary = Game.workers[i]
	var n: Node3D = wnodes[i]
	n.rotation.x = 0.0
	n.rotation.z = 0.0
	if w.dead or w.away != null:
		return  # ушёл на вылазку: on_left сам ведёт его к выходу
	kill_walk(i)
	var spot: Vector3 = WorldConfig.IDLE_SPOTS[i]
	var pts: Array = host.nav.path(n.position, spot)
	if pts.is_empty():
		pts = [spot]
	anim[i] = true
	walk_w(i, pts, 4.5).finished.connect(wander_done.bind(i))


# Анимация сотрудников и их прогулки по бункеру
func update_workers(delta: float) -> void:
	var tt := Time.get_ticks_msec() / 1000.0
	for i in wnodes.size():
		_work_sync(i)
		if i < work_st.size() and int(work_st[i]) == 2:
			M.work_pose(wnodes[i], tt)  # стоит у места и работает руками
		else:
			M.animate(wnodes[i], tt, anim[i] and not (i < host.rest.sleep_st.size() and host.rest.sleep_st[i] == 2))
		# точка разговора всегда совпадает с тем, где сотрудник стоит сейчас
		if (wnodes[i] as Node3D).has_meta("stand"):
			(wnodes[i] as Node3D).set_meta("stand", (wnodes[i] as Node3D).position)
	if trader_node != null and is_instance_valid(trader_node):
		M.animate(trader_node, tt, _trader_walking)
	for e in _extras.duplicate():
		if is_instance_valid(e):
			M.animate(e, tt, true)
		else:
			_extras.erase(e)
	# сотрудники иногда прогуливаются по бункеру
	if not Game.paused and not Game.modal_open and not Game.cinematic:
		for i in wnodes.size():
			if anim[i] or i >= wander_cd.size():
				continue
			var w: Dictionary = Game.workers[i]
			if w.dead or w.away != null:
				continue
			wander_cd[i] -= delta
			if wander_cd[i] <= 0.0:
				wander_cd[i] = randf_range(25.0, 70.0)
				var spot: Vector3 = WorldConfig.IDLE_SPOTS[randi() % WorldConfig.IDLE_SPOTS.size()]
				if spot.distance_to((wnodes[i] as Node3D).position) > 1.0:
					var pts := host.nav.path((wnodes[i] as Node3D).position, spot)
					if pts.size() > 0:
						anim[i] = true
						walk_w(i, pts, 4.5).finished.connect(wander_done.bind(i))


# ---------- напарник: в первый день сам предлагает осмотреться и ведёт по бункеру ----------
func maybe_start_tour() -> void:
	if tour_active or wnodes.is_empty():
		return
	# только новая игра: самое начало первого дня (запас в несколько секунд — на случай открытого меню)
	if Game.day() != 1 or Game.t >= 480 or Game.modal_open or Game.cinematic:
		return
	var w: Dictionary = Game.workers[0]
	if w.dead or w.away != null:
		return
	tour_active = true
	wander_cd[0] = 9999.0
	anim[0] = false
	_start_tour.call_deferred()


func _tour_stop() -> bool:
	# осмотр прерван: конец игры, напарник умер или его отправили на вылазку
	if Game.end_state != "" or Game.workers.is_empty() or wnodes.is_empty():
		return true
	var w: Dictionary = Game.workers[0]
	return w.dead or w.away != null


func _tour_finish() -> void:
	tour_active = false
	if wander_cd.size() > 0:
		wander_cd[0] = randf_range(8.0, 40.0)
	if tour_lbl != null and is_instance_valid(tour_lbl):
		tour_lbl.queue_free()
	tour_lbl = null


func _tour_bubble() -> Label3D:
	if tour_lbl != null and is_instance_valid(tour_lbl):
		return tour_lbl
	var l := Label3D.new()
	l.font_size = 38
	l.pixel_size = 0.01
	l.width = 400.0  # 4 м: реплика сворачивается в «облачко» над головой, а не в колонну
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 16
	l.modulate = Color(1.0, 0.97, 0.85)
	l.position = Vector3(0, 2.1, 0)
	(wnodes[0] as Node3D).add_child(l)
	tour_lbl = l
	return l


func _tour_say(text: String, secs: float, next: Callable) -> void:
	if _tour_stop():
		_tour_finish()
		return
	anim[0] = false  # на месте речи он стоит, а не «шагает на месте»
	var l := _tour_bubble()
	l.text = text
	l.visible = true
	var tw := host.create_tween()
	tw.tween_interval(secs)
	tw.tween_callback(next)


func _tour_go(pts: Array, next: Callable) -> void:
	if _tour_stop():
		_tour_finish()
		return
	if tour_lbl != null and is_instance_valid(tour_lbl):
		tour_lbl.visible = false
	anim[0] = true
	wander_cd[0] = 9999.0
	walk_w(0, pts, 4.5).finished.connect(next)


func _start_tour() -> void:
	if _tour_stop():
		_tour_finish()
		return
	var n: Node3D = wnodes[0]
	anim[0] = false
	# напарник сразу рядом с героем: они спустились вместе и встречают друг друга
	var ps: Vector3 = (host.player as Node3D).position if host.player != null and is_instance_valid(host.player) else Vector3(-5, WorldConfig.H, -2)
	n.position = Vector3(ps.x + 1.5, WorldConfig.H, ps.z + 0.8)
	n.rotation.y = atan2(-(ps.x - n.position.x), -(ps.z - n.position.z))  # лицом к игроку
	if host.ui != null:
		host.ui.toast("%s: давай осмотримся — узнаем, что здесь есть." % Game.workers[0].name)
	# реплики начинаем почти сразу: пользователь жаловался, что напарник долго стоит молча, пока идёт время
	var wait := host.create_tween()
	wait.tween_interval(1.0)
	wait.tween_callback(func():
		_tour_say("Ну вот, мы на месте. Давай осмотримся — узнаем, что здесь есть.", 5.0, _tour_to_garden))


func _tour_to_garden() -> void:
	# сам идёт первым к месту, где должна стоять грядка
	var stand := Vector3(-8, WorldConfig.H, 10.6)
	for st in host.station_ctl.stations:
		if st.id == "garden":
			stand = st.d.stand
			break
	_tour_go(host.nav.path((wnodes[0] as Node3D).position, stand), _tour_garden_say)


func _tour_garden_say() -> void:
	_tour_say("Эй, здесь бы хорошо встала грядка — хоть будет что есть.", 5.5, _tour_to_fc)


func _tour_to_fc() -> void:
	# отходит от грядки и ведёт к метеостанции — там говорит про запасы и ресурсы
	var stand := Vector3(2, WorldConfig.H, -5.2)
	for n in host.interactables:
		if n.has_meta("act") and String(n.get_meta("act")) == "fc" and n.has_meta("stand"):
			stand = n.get_meta("stand")
			break
	_tour_go(host.nav.path((wnodes[0] as Node3D).position, stand), _tour_fc_say)


func _tour_fc_say() -> void:
	_tour_say("Осмотрелись! Теперь ресурсы: отправь меня на вылазку — принесу металл, пластик и резину для грядки.", 6.5, _tour_home)


func _tour_home() -> void:
	if _tour_stop():
		_tour_finish()
		return
	var spot: Vector3 = WorldConfig.IDLE_SPOTS[0]
	anim[0] = true
	walk_w(0, host.nav.path((wnodes[0] as Node3D).position, spot), 4.5).finished.connect(_tour_done)


func _tour_done() -> void:
	anim[0] = false
	_tour_finish()
