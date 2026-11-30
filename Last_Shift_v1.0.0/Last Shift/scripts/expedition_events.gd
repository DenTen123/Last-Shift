extends RefCounted
## События на вылазках: сотрудник звонит из поля и спрашивает, что делать.
## Чистая логика без сцены: Game передаёт контекст, получает описание и исход выбора.
##
## ctx (контекст звонка): {name, prof, hp, st, wind, temp, cloud, night, tool, pack,
##                         food, medkit, herbs, water, loyal}
## Исход resolve(): {msg, give:{res:n}, take:{res:n}, hp:int, st:int, sick:bool,
##                   delay:int (мин), risk:float (прибавка к риску травмы), loyal:int, xp:int}

# safe — номер самого осторожного варианта: его выбирают за вас, если не взять трубку
const EVENTS := {
	"cellar": {
		"title": "Тайник в подвале",
		"text": "{name}: «Тут разрушенный дом, а в полу люк. Внизу, кажется, чей-то тайник. Лезть? Там темно и всё может обвалиться.»",
		"safe": 2,
		"options": [
			{"label": "Спуститься за тайником", "hint": "Много добычи, но риск травмы. Ночью и при слабых силах опаснее; инженер, разведчик и механик справятся лучше."},
			{"label": "Осмотреть только вход", "hint": "Немного добычи, почти без риска."},
			{"label": "Не лезть, идти дальше", "hint": "Ничего не получите, ничего не потеряете."},
		],
	},
	"strangers": {
		"title": "Чужая группа на дороге",
		"text": "{name}: «Впереди люди, четверо, с рюкзаками. Нас пока не заметили. Что делаем?»",
		"safe": 1,
		"options": [
			{"label": "Обменяться (отдать 2 еды)", "hint": "Они дадут вдвое больше припасов. Нужно 2 еды на складе.", "need": {"food": 2}},
			{"label": "Обойти стороной", "hint": "Безопасно, но крюк съест часть добычи. В ветреную погоду и ночью незаметнее; разведчик и охотник проходят без потерь."},
			{"label": "Напасть из засады", "hint": "Большая добыча, если выиграет. Проигрыш — тяжёлая травма. Ночью шансы выше; охотник и механик сильнее."},
		],
	},
	"storm": {
		"title": "Надвигается непогода",
		"text": "{name}: «Небо чернеет, ветер крепчает. Переждать в укрытии, идти домой сейчас или добирать, пока не накрыло?»",
		"safe": 0,
		"options": [
			{"label": "Переждать в укрытии", "hint": "Безопасно, но вернётся на час-другой позже."},
			{"label": "Идти домой прямо сейчас", "hint": "Вернётся вовремя, но в холод и ветер может заболеть."},
			{"label": "Добирать, пока не накрыло", "hint": "Дополнительная добыча, но высок риск травмы. В сильный ветер это очень опасно."},
		],
	},
	"wounded": {
		"title": "Раненый на обочине",
		"text": "{name}: «У дороги лежит человек, перевязан кое-как. Живой. Помочь? Он просит лекарство.»",
		"safe": 2,
		"options": [
			{"label": "Помочь аптечкой", "hint": "Аптечка уйдёт, зато благодарность и лояльность. Нужна 1 аптечка.", "need": {"medkit": 1}},
			{"label": "Помочь травами", "hint": "Нужны 2 травы. Поменьше эффекта, но тоже честно.", "need": {"herbs": 2}},
			{"label": "Пройти мимо", "hint": "Ничего не теряете. Сотрудник это запомнит."},
		],
	},
	"car": {
		"title": "Брошенная машина",
		"text": "{name}: «Тут разбитая машина. Бак пробит, но ещё что-то осталось. Разбирать долго и шумно, зато есть чем поживиться.»",
		"safe": 2,
		"options": [
			{"label": "Разобрать целиком", "hint": "Топливо, резина, металл. Займёт лишний час; с буром и магнитом выход больше. Ночью шум привлекает чужих."},
			{"label": "Снять только то, что на виду", "hint": "Немного металла и резины, быстро и тихо."},
			{"label": "Оставить как есть", "hint": "Ничего не получите."},
		],
	},
	"water": {
		"title": "Водонапорная башня",
		"text": "{name}: «Нашёл башню с цистерной: вода мутная, но живая. Если набрать, придётся поработать и возвращаться с грузом.»",
		"safe": 1,
		"options": [
			{"label": "Набрать побольше воды", "hint": "Много воды, но тяжело: в жару или при слабых силах хуже, лишний час на сборы."},
			{"label": "Набрать сколько унесёт налегке", "hint": "Немного воды, без задержки."},
			{"label": "Не рисковать", "hint": "Ничего не получите."},
		],
	},
	"dogs": {
		"title": "Дикие собаки",
		"text": "{name}: «Стая собак, голодные. Идут прямо на меня. Решай, что делать!»",
		"safe": 0,
		"options": [
			{"label": "Бросить еду и отступить", "hint": "Безопасно. Нужна 1 еда на складе.", "need": {"food": 1}},
			{"label": "Бежать", "hint": "Шанс уйти целым. С низкими силами догонят."},
			{"label": "Драться", "hint": "Риск тяжёлой травмы, но победа даст мясо. Охотник справится лучше."},
		],
	},
}

# Условия: какие события возможны при данных обстоятельствах
static func eligible(id: String, ctx: Dictionary) -> bool:
	match id:
		"storm":
			return int(ctx.wind) >= 10 or int(ctx.cloud) > 80
		"dogs":
			return bool(ctx.night) or int(ctx.temp) < -4
		"water":
			return true
		_:
			return true


static func pick(ctx: Dictionary, rng: RandomNumberGenerator) -> String:
	var pool: Array = []
	for id in EVENTS:
		if eligible(id, ctx):
			# ночью и в плохую погоду чаще то, что с этим связано
			var w := 2 if (id == "storm" and (int(ctx.wind) >= 12)) or (id == "dogs" and bool(ctx.night)) else 1
			for _i in w:
				pool.append(id)
	return pool[rng.randi() % pool.size()]


static func title(id: String) -> String:
	return String(EVENTS[id].title)


static func text(id: String, ctx: Dictionary) -> String:
	return String(EVENTS[id].text).replace("{name}", String(ctx.name))


static func safe_option(id: String) -> int:
	return int(EVENTS[id].safe)


static func option_enabled(id: String, opt: int, stock: Dictionary) -> bool:
	var o: Dictionary = EVENTS[id].options[opt]
	if not o.has("need"):
		return true
	for k in o.need:
		if int(stock.get(k, 0)) < int(o.need[k]):
			return false
	return true


# --- вспомогательные шансы ---
static func _skilled(prof: String, list: Array) -> float:
	return 1.0 if list.has(prof) else 0.0


static func _clamp01(x: float) -> float:
	return clampf(x, 0.02, 0.95)


# Основная функция: исход выбранного варианта. rng передаётся снаружи (тесты задают seed).
static func resolve(id: String, opt: int, ctx: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var out := {"msg": "", "give": {}, "take": {}, "hp": 0, "st": 0, "sick": false, "delay": 0, "risk": 0.0, "loyal": 0, "xp": 0}
	var prof := String(ctx.prof)
	var night := bool(ctx.night)
	var wind := int(ctx.wind)
	var st := int(ctx.st)
	var hp := int(ctx.hp)
	var name := String(ctx.name)
	var tool := String(ctx.tool)
	match id:
		"cellar":
			match opt:
				0:
					var p_hurt := 0.30 + (0.15 if night else 0.0) + (0.10 if st < 50 else 0.0) \
						- 0.12 * _skilled(prof, ["engineer", "scout", "mechanic"])
					p_hurt = _clamp01(p_hurt)
					var n := rng.randi_range(4, 6) + (1 if prof == "engineer" else 0)
					out.give = _mixed(["metal", "wire", "plastic", "fuel", "chips", "food"], n, rng)
					out.xp = 15
					if rng.randf() < p_hurt:
						out.hp = -rng.randi_range(15, 35)
						out.msg = "%s достал тайник, но перекрытие просело: травма. Добыча при нём." % name
					else:
						out.msg = "%s спустился и вынес тайник целиком." % name
				1:
					out.give = _mixed(["metal", "plastic", "wire"], rng.randi_range(1, 2), rng)
					out.msg = "%s осмотрел вход и вытащил то, что лежало сверху." % name
				_:
					out.msg = "%s не стал лезть в подвал и пошёл дальше." % name
		"strangers":
			match opt:
				0:
					out.take = {"food": 2}
					out.give = _mixed(["metal", "plastic", "wire", "fuel", "rubber", "herbs"], 5, rng)
					out.loyal = 2
					out.msg = "Обмен прошёл мирно: за 2 еды %s вернётся с добычей." % name
				1:
					var smooth := prof == "scout" or prof == "hunter" or wind >= 12 or night
					if smooth:
						out.msg = "%s обошёл чужаков незаметно и ничего не потерял." % name
					else:
						out.delay = 60
						out.msg = "%s сделал крюк в стороне от чужих: пошёл дольше, вернётся позже." % name
				_:
					var p_win := 0.40 + (0.15 if night else 0.0) + (0.15 if hp >= 80 else 0.0) \
						+ 0.15 * _skilled(prof, ["hunter", "mechanic"]) - (0.15 if st < 50 else 0.0)
					p_win = _clamp01(p_win)
					if rng.randf() < p_win:
						out.give = _mixed(["metal", "plastic", "wire", "fuel", "rubber", "food", "medkit"], 7, rng)
						out.xp = 25
						out.loyal = -1
						out.msg = "%s налетел из засады и забрал их припасы. Крови немного." % name
					else:
						out.hp = -rng.randi_range(30, 50)
						out.risk = 0.1
						out.msg = "Засада сорвалась: %s тяжело ранен, еле ушёл ни с чем." % name
		"storm":
			match opt:
				0:
					out.delay = 90
					out.msg = "%s переждал непогоду в укрытии и вернётся с опозданием." % name
				1:
					var p_sick := 0.45 if (int(ctx.temp) < -5 or wind >= 12) else 0.20
					if rng.randf() < p_sick:
						out.sick = true
						out.msg = "%s добежал домой вовремя, но продрог и слёг." % name
					else:
						out.msg = "%s вернулся вовремя, непогода не успела накрыть." % name
				_:
					out.give = _mixed(["metal", "plastic", "wire", "fuel", "rubber"], rng.randi_range(2, 4), rng)
					var p_hurt := 0.30 + (0.25 if wind >= 16 else (0.10 if wind >= 10 else 0.0))
					out.xp = 10
					if rng.randf() < _clamp01(p_hurt):
						out.hp = -rng.randi_range(20, 40)
						out.msg = "%s набрал ещё добычи, но его накрыло ветром: травма." % name
					else:
						out.msg = "%s успел набрать ещё добычи до непогоды." % name
		"wounded":
			match opt:
				0:
					out.take = {"medkit": 1}
					out.give = {"food": 2, "herbs": 2}
					out.loyal = 6
					out.xp = 20
					out.msg = "Раненый выжил. В благодарность отдал припасы; %s горд собой." % name
				1:
					out.take = {"herbs": 2}
					out.give = {"food": 2}
					out.loyal = 3
					out.xp = 15
					out.msg = "%s перевязал раненого травами. Тот поделился едой." % name
				_:
					out.loyal = -4
					out.msg = "%s прошёл мимо и потом долго молчал." % name
		"car":
			match opt:
				0:
					var m := 1.5 if (tool == "drill" or tool == "magnet") else 1.0
					out.give = {"fuel": int(round(rng.randi_range(2, 3) * m)),
						"rubber": int(round(rng.randi_range(2, 3) * m)),
						"metal": int(round(rng.randi_range(2, 4) * m))}
					out.delay = 60
					out.xp = 15
					if night and rng.randf() < 0.30:
						out.hp = -rng.randi_range(15, 30)
						out.msg = "%s разобрал машину, но шум привлёк чужих: травма." % name
					else:
						out.msg = "%s разобрал машину до последнего болта." % name
				1:
					out.give = {"metal": rng.randi_range(1, 2), "rubber": 1}
					out.msg = "%s снял с машины что было на виду и ушёл." % name
				_:
					out.msg = "%s оставил машину в покое." % name
		"water":
			match opt:
				0:
					var heavy := st < 50 or int(ctx.temp) > 28
					out.give = {"water": rng.randi_range(6, 8) - (2 if heavy else 0)}
					out.delay = 60
					out.st = -10 if heavy else 0
					out.msg = "%s набрал воды и вернётся тяжело гружёный." % name
				1:
					out.give = {"water": rng.randi_range(2, 3)}
					out.msg = "%s набрал воды налегке." % name
				_:
					out.msg = "%s не стал связываться с водой." % name
		"dogs":
			match opt:
				0:
					out.take = {"food": 1}
					out.msg = "%s бросил собакам еду и тихо отступил." % name
				1:
					var p_escape := 0.55 + (0.2 if st >= 60 else -0.2) + 0.1 * _skilled(prof, ["scout", "hunter"])
					if rng.randf() < _clamp01(p_escape):
						out.msg = "%s ушёл от стаи." % name
					else:
						out.hp = -rng.randi_range(15, 35)
						out.msg = "Собаки догнали %s: покусан." % name
				_:
					var p_win := 0.35 + 0.30 * _skilled(prof, ["hunter"]) + (0.15 if hp >= 80 else 0.0) - (0.15 if st < 50 else 0.0)
					if rng.randf() < _clamp01(p_win):
						out.give = {"food": 3}
						out.xp = 20
						out.msg = "%s отбился от стаи и принёс мясо." % name
					else:
						out.hp = -rng.randi_range(30, 50)
						out.msg = "%s отбился, но тяжело ранен." % name
	return out


# n единиц, случайно распределённых по списку видов
static func _mixed(kinds: Array, n: int, rng: RandomNumberGenerator) -> Dictionary:
	var out := {}
	for _i in n:
		var k: String = kinds[rng.randi() % kinds.size()]
		out[k] = int(out.get(k, 0)) + 1
	return out
