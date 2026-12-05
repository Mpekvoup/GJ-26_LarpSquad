extends Resource
## Одна игральная карта. Каждая карта — отдельный файл .tres в data/cards/,
## поэтому менять названия, силу и редкость можно в инспекторе без кода.
## Когда будут готовы модели/арт карт, достаточно заполнить поле art.

enum Effect {
	STRENGTH,  ## +value к атаке на следующий бой.
	SHIELD,    ## +value к защите на следующий бой.
	HEAL,      ## +value здоровья.
	HASTE,     ## Следующий шаг — до value гексов, промежуточные тайлы пропускаются.
	SNEAK,     ## value шагов можно проходить гексы врагов без боя; в бою — побег с арены.
	INSIGHT,   ## Всё подземелье (и враги) видно value ходов, потом туман возвращается.
	RICOCHET,  ## Только в бою: следующий удар бьёт всех врагов группы.
	FIREBALL,  ## Только в бою: выбрать и кликнуть врага — огненный шар на value урона.
	SWORD,     ## Атака мечом в бою (value урона). Всегда в руке, возвращается после удара.
	DODGE,     ## Только в бою: следующая атака врагов по герою промахивается.
	SLINGSHOT, ## Только в бою: камень по дуге, value урона, враг пропускает свой ход.
	BOW,       ## Только в бою: стрела-луч, value урона, парировать нельзя.
}

## Редкость: цвет обводки карты в руке и шанс выпасть наградой.
enum Rarity { COMMON, RARE, EPIC, LEGENDARY }

@export var title := "Card"
## Текст на карте; {v} заменяется на value.
@export_multiline var description := ""
@export var effect: Effect = Effect.STRENGTH
@export var value := 1
@export var rarity: Rarity = Rarity.COMMON
## Цена в синей мане (спелл-карты, только на арене). 0 — карта бесплатная.
@export var mana_cost := 0
## Цвет рубашки заглушки.
@export var color := Color(0.4, 0.4, 0.4)
## Арт карты на всю карту (картинки в data/cards/card_tex/). Пусто — рисуется заглушка.
@export var art: Texture2D


func get_text() -> String:
	return description.replace("{v}", str(value))
