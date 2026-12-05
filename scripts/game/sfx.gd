extends RefCounted
## Звуки игры: Sfx.play("hit") — одна строка в любом скрипте.
##
## У звука может быть несколько вариантов (берётся случайный) и разброс высоты,
## чтобы частые звуки (шаги, удары) не звучали одинаково. Плееры создаются
## на лету в корне дерева и удаляются, когда звук доиграл; звуки играют и на паузе
## (кнопки меню). Если файл ещё не импортирован редактором — грузится напрямую.
##
## Свои звуки — assets/sounds/*.wav, остальные — Kenney (CC0, assets/sounds/kenney).

const DIR := "res://assets/sounds/"
const K := "res://assets/sounds/kenney/"

## имя → [файлы, громкость дБ, разброс высоты]
const SOUNDS := {
	# --- герой и доска
	"step": [[DIR + "step.wav"], -4.0, 0.12],
	"enemy_step": [[K + "enemy_step_1.ogg", K + "enemy_step_2.ogg", K + "enemy_step_3.ogg"], -10.0, 0.15],
	"chest": [[K + "coins_1.ogg", K + "coins_2.ogg"], -2.0, 0.05],
	"chest_creak": [[K + "creak.ogg"], -6.0, 0.05],
	"level": [[K + "page.ogg"], -4.0, 0.0],
	# --- карты
	"deal": [[K + "card_slide_1.ogg", K + "card_slide_2.ogg", K + "card_slide_3.ogg"], -6.0, 0.1],
	"card_select": [[K + "card_place_1.ogg"], -4.0, 0.08],
	"card_play": [[K + "card_place_2.ogg", K + "card_shove.ogg"], -4.0, 0.08],
	"draw_sword": [[K + "draw_sword.ogg"], -3.0, 0.06],
	"heal": [[K + "heal.ogg"], -6.0, 0.0],
	"shield": [[K + "shield.ogg"], -6.0, 0.05],
	"error": [[K + "ui_error.ogg"], -8.0, 0.0],
	# --- кубики
	"dice_throw": [[K + "dice_throw_1.ogg", K + "dice_throw_2.ogg"], -2.0, 0.08],
	"dice_land": [[K + "die_land_1.ogg", K + "die_land_2.ogg"], -6.0, 0.1],
	# --- бой
	"swing": [[DIR + "swing.wav"], -4.0, 0.1],
	"hit": [[DIR + "hit_1.wav", DIR + "hit_3.wav"], -5.0, 0.08],
	"punch": [[K + "punch_1.ogg", K + "punch_2.ogg"], -3.0, 0.1],
	"hurt": [[K + "punch_heavy_1.ogg", K + "punch_heavy_2.ogg"], -2.0, 0.08],
	"parry": [[DIR + "parry.wav"], -3.0, 0.05],
	"enemy_lunge": [[DIR + "dodge_1.wav"], -8.0, 0.15],
	"dodge": [[DIR + "dodge_2.wav"], -2.0, 0.05],
	"enemy_defeat": [[DIR + "enemy_defeat.wav"], -7.0, 0.1],
	"fire_cast": [[K + "fire_whoosh.ogg"], -4.0, 0.08],
	"explosion": [[K + "explosion_1.ogg", K + "explosion_2.ogg"], -2.0, 0.08],
	"explosion_low": [[K + "explosion_low.ogg"], -6.0, 0.05],
	"bow": [[K + "bow_twang.ogg"], -2.0, 0.08],
	"arrow_hit": [[K + "arrow_hit_1.ogg", K + "arrow_hit_2.ogg"], -2.0, 0.08],
	"sling": [[K + "sling_stretch.ogg"], -3.0, 0.1],
	"stone_hit": [[K + "stone_hit_1.ogg", K + "stone_hit_2.ogg"], -3.0, 0.1],
	# --- здоровье и интерфейс
	"low_health": [[DIR + "low_health_3.wav"], -9.0, 0.0],
	"low_health_loop": [[DIR + "low_health_1.wav"], -14.0, 0.0],
	"death": [[K + "death_bong.ogg"], 0.0, 0.0],
	"quest_tick": [[K + "quest_tick.ogg"], -8.0, 0.05],
	"quest_done": [[K + "quest_done.ogg"], -4.0, 0.0],
	"ui_click": [[K + "ui_click.ogg"], -6.0, 0.05],
	"ui_hover": [[K + "ui_hover.ogg"], -14.0, 0.05],
	"ui_open": [[K + "ui_open.ogg"], -6.0, 0.0],
	"ui_close": [[K + "ui_close.ogg"], -6.0, 0.0],
}

static var _cache := {}
static var _last := {}   ## имя → время последнего запуска (чтобы не наслаивать одинаковые)


## Сыграть звук. volume — добавка к громкости из таблицы, дБ.
## Возвращает плеер (можно остановить), или null.
static func play(name: String, volume := 0.0, pitch := 1.0) -> AudioStreamPlayer:
	var spec: Array = SOUNDS.get(name, [])
	if spec.is_empty():
		push_warning("Sfx: нет звука " + name)
		return null
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	# Один и тот же звук не чаще раза в 40 мс (например, удары рикошета разом).
	var now := Time.get_ticks_msec()
	if now - int(_last.get(name, -1000)) < 40:
		return null
	_last[name] = now
	var files: Array = spec[0]
	var stream := _load(files[randi() % files.size()])
	if stream == null:
		return null
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = float(spec[1]) + volume
	var spread: float = spec[2]
	p.pitch_scale = pitch * (1.0 + randf_range(-spread, spread))
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	tree.root.add_child(p)
	p.finished.connect(p.queue_free)
	p.play()
	return p


static func _load(path: String) -> AudioStream:
	if _cache.has(path):
		return _cache[path]
	var s: AudioStream = null
	if ResourceLoader.exists(path):
		s = load(path) as AudioStream
	if s == null:
		# Ещё не импортирован — читаем файл как есть.
		var abs := ProjectSettings.globalize_path(path)
		if path.ends_with(".ogg"):
			s = AudioStreamOggVorbis.load_from_file(abs)
		elif path.ends_with(".wav"):
			s = AudioStreamWAV.load_from_file(abs)
	if s == null:
		push_warning("Sfx: не удалось загрузить " + path)
	_cache[path] = s
	return s
