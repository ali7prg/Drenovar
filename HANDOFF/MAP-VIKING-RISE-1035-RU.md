# Карта как в Viking Rise — состояние работы (сборка 1035, начато 2026-12-05)

Ветка клиента: `claude/game-map-viking-rise-refs-iolhit`, база — сборка 1034 (`claude/relaxed-goldberg-m3ezfs`, 6a0b828).
Сервер: `drenovar-server`, ветка `claude/relaxed-goldberg-m3ezfs` (59f15c3, живой код quests-1034 = 31d0ec4).
В этой сессии запись в drenovar-server отклонена (только чтение): серверные изменения готовятся патчем в
`server-patches/<имя>/` и выкладываются только после прямого «да» владельца.

Параллельно (другая сессия) идёт работа по животным в ветке `claude/drenova-animals-ui-animations-5jurr7`: она
меняет `landscape.gd`, `main.gd`, `battle_fx.gd`, `actor_director.gd`, `adventure_panels.gd`, `adventure_audio.gd`,
`world_cards.gd`, `combat_audio.gd`, `creature_visuals.gd`, `sound.gd`. В этих файлах — только короткие «крючки»,
основной код — в новых файлах.

## Задача владельца (по видео-референсам Viking Rise, 1 в 1)
1. Лесное приключение: отряд (лошадь + люди) идёт к «Пункту приёма у поселения» вдоль стены и проходит сквозь неё
   (видео владельца из ПК-версии, ратуша V). Маршрут должен быть разумным: через ворота / снаружи, без прохода
   сквозь заборы и стены.
2. Река широкая и реалистичная, как у Viking Rise (сейчас — узкая голубая полоска).
3. Плац: войска стоят блоками в шеренгах, в центре — спарринг-пары ходят туда-сюда; по нажатию блок подсвечивается,
   вскидывает оружие и издаёт боевой клич.
4. Войско можно отправить в ЛЮБОЕ пустое место (карточка «Открытое поле» + «Марш»), перетащить мышкой на новое место,
   вернуть домой; войско не видно внутри базы — появляется у стены/ворот плавно и плавно исчезает при возвращении;
   идёт чуть быстрее, чем сейчас; плавно и оптимизированно.
5. Все деревья заменить тремя моделями владельца (ель, дуб, лиственное), средняя плотность как у Viking Rise,
   без анимации ветра (падение при рубке оставить), внутри базы с ратуши III деревьев нет.
6. Туман как у Viking Rise (плотные мягкие объёмные облака над неразведанной землёй).
7. После всего — одна сборка Windows, на ней проверка плавности, отклика кнопок и оптимизации.

Порядок агентов (строго по одному, каждый сверяется с референсами и дорабатывается до идеала):
1 → 5 (деревья) → 2 (река) → 6 (туман) → 3 (плац) → 4 (марш) → 7.

## Референсы
Видео в загрузках сессии (повёрнуты: реальный кадр 1920×888, альбомный). Ключевые кадры нарезаются так:
`ffmpeg -ss <сек> -i <видео> -frames:v 1 -vf scale=1280:-2 out.png` (поворот ffmpeg применяет сам).
- fe8e2675 (03-21-14) — туман: белые объёмные облака клубятся над неразведанной землёй, мягкий край, тени облаков.
- 88430551 (03-23-57) — касание пустого поля → карточка «Открытое поле» + «Марш» → окно «Создать войско» →
  войско выходит из стены, зелёная пунктирная стрелка к зелёной метке, зелёное имя над отрядом, справа «1/4».
- b13d221e (03-23-57) — перетаскивание войска: зажать отряд, тянуть → зелёная стрелка к зелёному флажку, отпустить → идёт.
- 9174896d (03-24-39) — нажатие на стоящее войско: белый пунктирный круг, портрет командира, кнопки «эмоция» и
  «вернуться»; при возвращении войско идёт к стене и растворяется у неё.
- db86f407 (03-25-46) — плац: 4 блока по ~6×6 в шеренгах, спарринг в центре, командир; по нажатию блок
  подсвечивается зелёным, вскидывает оружие, клич (пики громкости на 3,75 / 6,25 / 7,5–8 / 9,25 с).
- b638f5ad (03-29-55) — деревья вокруг поселения: группы-рощицы по 3–15 деревьев, между ними открытые поляны и дороги.
- 435cf32e (03-30-41) — широкая река (шире трёх зданий), мосты, тёмно-бирюзовая глубина, светлое мелководье у берега,
  мелкая рябь, блики, пена вдоль берега.
- 2cc4a5ed (03-40-27) — НАША игра, баг: отряд идёт вдоль стены и сквозь неё к «Welcome point by the settlement».

## Карта кода (HEAD 6a0b828)
- Лесной слой рисуется в сцене города (`forest_world` — дочерний узел Landscape): город ±56 м, лес ±112 м.
  Стены/ворота — `stage.walls` (`src/city_walls.gd`), `stage.gate_node`.
- Маршрут отряда в лесу: сервер шлёт `squad.move.path`; `path_motion.gd`; `actor_director.gd` `route_for()` l.602,
  `predict()` l.456, `predicted_path()` l.544, `walk_plan()` l.751, `squad_rest_pose()` l.1334,
  `horse_origin_spots()` l.1047, `origin_shift()` l.1190; `forest_atlas.gd` `visual_path()` l.323, `meander()` l.199,
  `HOME_RECEPTION = (-7,-51)` l.18; `forest_world.poi_position()` l.1542, `atlas_node_of()` l.1593. Проверки стены
  у отряда нет — причина бага.
- Стена: `city_walls.gd` `YARD_BY_HALL {1:31,2:34,3:38,4:42,5:46}`, центр = ратуша + (0,5), `inside()` l.91,
  `radius_at()` l.80, `blocks()` l.95, `gate_path()` / `leave_through_gate()` l.689/736.
- Река в городе: `landscape.gd` `build_water()` l.849 из `assets/game.json` `water` (ширина 8,3–14,3 м),
  рельеф `raw_city_height()` l.779 (центр x = z+66+8·sin(0.068z)+3.5·cos(0.127z+0.3)+9·exp(-((z+25)/15)²),
  полуширина 4.3+0.65·sin(0.093z+1.4)). По умолчанию видимая река — `forest_river.gdshader` (подмена в
  `forest_world._restyle_river()` l.550). Мир: `build_world_water()` l.953 + `water.gdshader`. Сервер:
  `DRENOVAR-Server-v92/dist/city/landform.js` (`riverCenter`, `riverWidth`, `plantable`) — по ним строятся пути и паромы.
- Плац: `landscape.gd` `sync_parade()` l.2024, `present_parade()` l.2118 (только «Idle»), `formations.gd`
  `parade_slots()` l.63; касаний нет (`main.gd` `pick_marker()` l.7661). Звук: `src/audio/sound.gd` `sfx()`,
  банк `sound_bank.gd` из `assets/audio/audio_manifest.json` (`godot/tools/audio/make_bank.py`).
- Походы: `main.gd` `compose_march()` l.4538, предпросмотр `native/game/march-preview`, приказ `deploy`/`worldMarch`
  всегда с `encounterId`; отрисовка `landscape.gd` `present_armies()` l.3244, `route_for()` l.2760 (выход через
  ворота), скорость = длина / (arrivesAt − startsAt); образец «перетаскивания» — `v6_build.gd` перенос здания.
  Сервер: `v6/marches.mjs` (`preview`, `send`, `recall`), `navigation.mjs` (`marchRoute`, `cityRoute`, `wallPass`).
- Деревья: по умолчанию `forest_world.build_city_forest()` l.786 (`forest_layout_v2.json`, модели
  `assets/forest_rescue/forest/lf_env_*.glb`, `forest_canopy.gd`, `forest_impostors.gd`); старый путь —
  `landscape.gd` `build_forest()` l.1100 (`assets/city/forest60/`); ветер — `forest_painted.gdshaderinc` l.111–151;
  рубка — `city_works.gd` `topple_tree()` l.701 (берёт старую модель); мир — `build_world_scenery()` l.1303.
- Туман: `forest_rescue/world/forest_fog.gd` + `forest_fog.gdshader` (сетка 56×56 по 4 м, SDF, raymarch),
  приёмники `forest_fog_receiver.gdshaderinc`; на карте мира — только глубинный туман окружения.

## Окружение облачного контейнера
- Godot 4.6.3: `/opt/godot/Godot_v4.6.3-stable_linux.x86_64`, обёртка `gd` (flock — один процесс Godot за раз).
  Проект импортирован (`godot/project/.godot`). Рендер: `xvfb-run -a -s "-screen 0 1920x1080x24" gd --rendering-driver opengl3 ...`.
- Фикстура сервера: `DRENOVAR_SERVER_ROOT=/home/user/drenovar-server DRENOVAR_QA_ADVENTURE=1 DRENOVAR_QA_CONDITIONAL=1
  DRENOVAR_QA_HALL=5 node --experimental-sqlite godot/tools/qa-v6-1022-server.mjs` (порт 8799).
- Старые `profile_*_capture.gd` упираются в экран входа (с 1033 нужен сервер) — снимать через фикстуру.

## Ход работы
(заполняется по мере выполнения)
