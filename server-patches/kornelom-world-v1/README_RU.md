# kornelom-world-v1 — Древний Корнелом на общей карте (предложение, не применено)

**Статус:** патч подготовлен и проверен локально. В `ali7prg/drenovar-server` он **не внесён и не выложен**.
Он меняет оригинальные файлы v92 `gameplay37/server/catalog.mjs` и `world62.mjs`, поэтому его одобряет
владелец: новые SHA-256 вносятся в `PATCHES/approved-original-modifications.json` только после ревью.

Патч применяется **поверх `creatures-world-v1`**: тот выводит на карту Камнеклыка и Драгора и вводит
`worldCreatureSites`. База — ветка `codex/combat-live-repair-20261116`, коммит `c6dbdb4`.

Клиент из ветки `claude/festive-tesla-20848f` уже умеет показывать Корнелома: модель, анимации, уровни,
звуки, портреты и `creatureModels.kornelom`. Пока патч не применён, сервер Корнелома не публикует, и на
карте его нет.

## Что меняется

| Файл | Изменение |
|---|---|
| `gameplay37/server/catalog.mjs` | Новый вид `kornelom` («Древний Корнелом»), см. таблицу ниже. |
| `gameplay37/server/world62.mjs` | `kornelom-1..3`: низкий старый лес, высота 2,5–9 м, уклон ≤ 0,6 на 3,2 м. Правила размещения те же, что у `creatures-world-v1`. `velkor-1..3`, `kamneklyk-*` и `dragor-*` стоят на прежних местах. |
| `v6/tests/world-creatures.test.mjs` | Ожидаемый список точек дополнен `kornelom-1..3`. Добавлена проверка высоты точек. Отдельный тест: поход на Корнелома I, серверный бой с `shockwave`, награда один раз, возврат, перезарядка. |

Параметры `kornelom` в `catalog.mjs`:

| Параметр | Значение |
|---|---|
| strength | 20 000 / 50 000 / 110 000 |
| hp | 4200 |
| attack / defense | 150 / 95 |
| speed | 2,4 |
| range | 3,2 |
| cooldown | 3 с |
| ability | `shockwave` |
| food | 2000 / 5000 / 12 000 |
| предмет | `heartwood` |
| редкий предмет | `forest_crystal` |
| respawn | 8 ч |

Точки (x, z): kornelom-1 (32,5; 7,5), kornelom-2 (−100; 10), kornelom-3 (−60; −25).
Требуемая ратуша: I / III / V, по общему правилу `creatureSpec`.

## Проверено (Node 22.23.5, с обоими патчами)

* `node --test v6/tests/*.test.mjs` — **76/76**.
* `python3 tools/run_original_tests.py` — **12/12**.

## Как применить после ревью

```bash
cd drenovar-server && git checkout -b feature/kornelom-world-v1 c6dbdb4
git apply ../Drenovar/server-patches/creatures-world-v1/creatures-world-v1.patch
git apply ../Drenovar/server-patches/kornelom-world-v1/kornelom-world-v1.patch
sha256sum DRENOVAR-Server-v92/gameplay37/server/world62.mjs    # 268d99de850fd5baa1338a217af765159c8db870e2231640f05e603546ae09f5
sha256sum DRENOVAR-Server-v92/gameplay37/server/catalog.mjs    # a923c4cbba7893f630eaaf739369136bbdafa0e3bc13b49b000ce820ed1f131c
```

SHA-256 файла патча: `c50863b3022e55ddf30bc7dbb2481b0f1bcecef3b718069c6f339fa1c6b9ced4`.
Выкладка на Worker не выполнялась, и этот документ её не разрешает.

**Название трофея.** Клиент показывает `heartwood` по ключу. Русское имя («Сердцевина древнего дуба»)
добавлено в клиент рядом с другими трофеями.
