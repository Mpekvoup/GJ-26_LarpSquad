extends Resource
## Одна игральная карта. Каждая карта — отдельный файл .tres в data/cards/,
## поэтому менять названия, силу и редкость можно в инспекторе без кода.
## Когда будут готовы модели/арт карт, достаточно заполнить поле art.

enum Effect {
	STRENGTH,  ## +value к атаке на следующий бой.
	SHIELD,    ## +value к защите на следующий бой.
	HEAL,      ## +value здоровья.
	HASTE,     ## Следующий шаг — до value гексов, промежуточные тайлы пропускаются.
	SNEAK,     ## Следующий тайл с врагами проходится без боя (и без награды).
}

enum Rarity { COMMON, RARE }

@export var title := "Card"
## Текст на карте; {v} заменяется на value.
@export_multiline var description := ""
@export var effect: Effect = Effect.STRENGTH
@export var value := 1
@export var rarity: Rarity = Rarity.COMMON
## Цвет рубашки заглушки.
@export var color := Color(0.4, 0.4, 0.4)
## Арт карты (пока пусто — рисуется заглушка).
@export var art: Texture2D


func get_text() -> String:
	return description.replace("{v}", str(value))
