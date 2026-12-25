# HANDOFF — пробег ЭБУ (UDS RID `0x295B`) на дашборд Studio

> Задание для агентов/контрибьюторов. Читать вместе с `AGENTS.md` (§2 Zero-Patch / Zero-Fake-Logic, §2.3 REA).
> Задача и статус по состоянию на момент записи этого файла.

## Цель

Вывести на дашборд Studio (SIMOS18.1, TC1791) **реальный пробег ЭБУ**, читаемый по диагностическому
идентификатору **`$295B`** (= UDS RID `0x295B`, ReadDataByIdentifier `0x22`). Это нужно, чтобы по дашборду
сверять результат внешнего редактора пробега (намотка + запись в DFlash): отредактировали DFlash →
загрузили в simemu → увидели на дашборде, что `$295B` отдаёт новое значение.

## Что такое `$295B`

`$295B` = **UDS RID `0x295B`** («Fahrleistung» / общий пробег, FR-имя `vhmd`). Это диагностический
идентификатор, а не калибровка/RAM-адрес (в `definitions/*.json` его нет). Запрос и ответ:

```
запрос:  22 29 5B          (ReadDataByIdentifier 0x295B)
ответ:   62 29 5B <data>   (положительный; <data> = значение пробега)
```

Читается, как внешний сканер, по CAN через ISO-TP на `0x7E0 → 0x7E8`. Значение считает и хранит сама
прошивка (в DFlash); симулятор ничего не подменяет и не пишет — только читает готовый ответ.

Важное различие (не путать):
- `simemu-bridge/src/mqb.rs` `odometer_km` + `KBI_Kilometerstand` (CAN `0x6B2/0x6B7`) — **пробег виртуальной
  приборки** (из физики, `bench_build.active.mileage.engine_km` → `session.rs:1498`). Это НЕ пробег ЭБУ.
- `$295B` — **собственный пробег ЭБУ в DFlash**, отдельная величина (ЭБУ также может брать дистанцию из
  `CTR_KM_CAN` с приборки — `lc_dist_sel` / `lc_can_dist_abs`).

## Что уже сделано (реализация)

1. **`crates/simemu-cli/src/studio/uds.rs`**
   - В `UdsStatus` добавлены поля `mileage_raw: Option<u32>` и `mileage_km: Option<f64>` (сериализуются,
     уходят в `GET /api/state` автоматически).
   - `decode_mileage(&[u8]) -> Option<(u32, f64)>` — разбор `data` ответа (big-endian `u32`, допускается 2 байта).
   - В `interpret()` добавлена ветка `[0x62, 0x29, 0x5B, d @ ..]` → заполняет `mileage_raw`/`mileage_km`.
   - В `job_on()` сохранение `mileage_raw`/`mileage_km` между запросами (как `coding`/`routine_status`).
   - Метод `UdsClient::read_mileage() -> CanFrame` (запрос `22 29 5B`).
   - Unit-тест `interprets_mileage_rid_295b`.
2. **`crates/simemu-cli/src/studio/session.rs`**
   - В `uds_request()` добавлен сервис `"mileage"` = `22 29 5B` (лейбл `ReadDataByIdentifier 0x295B (mileage)`).
3. **`crates/simemu-cli/src/studio/assets/diag.js`**
   - i18n-строки (`mileage`, `mileage_read`, `mileage_auto`, `mileage_none`, `mileage_raw`, `mileage_tip`).
   - Секция «Пробег ЭБУ» в панели UDS (только ECU): кнопка «Прочитать (22 29 5B)», чекбокс авто-опроса
     каждые 2 с (`AUTO_MIL`), поле значения (км + raw hex).
   - `milTick(s)` — авто-опрос `22 29 5B`; рендер пробега в `renderUds`.
   - `UDS_SHOW`-guard расширен, чтобы авто-опрос пробега не затирал ручные ответы тестера.

JS-ассеты внедряются через `include_str!` в `crates/simemu-cli/src/studio/assets.rs` (отдельного шага сборки JS нет).

## Открытый вопрос (обязательно закрыть)

**Формат ответа `0x295B`: сколько байт и масштаб (км / 0.1 км).** Сейчас принято: `u32` big-endian,
масштаб **`0.1 км`** (по аналогии с Simos12: `u32 @ +0x0E`, 0.1 км) — **предварительный, UNVERIFIED**.

Как закрыть:
1. FR-справочник (если появится `vault/docs/continental/Simos18 Funktionsrahmen.pdf` → `scripts/fr_tool.py`,
   искать `Fahrleistung` / `vhmd` / `295B`).
2. Эмпирически: на дампе с известным пробегом подать `22 29 5B` (кнопка на дашборде или SLCAN/`simemu can-server`
   + внешний сканер), сравнить `raw` с реальным пробегом и зафиксировать масштаб. После этого поправить
   `decode_mileage` (деление) и убрать пометку UNVERIFIED → `VERIFIED-T`.

## Дампы для теста (локально, вне git)

- `vault/firmwares/ecu/bench/8V0906264H__0005.bin` — PFlash (3 МБ, BSL-чтение; `paths.rs` сам достраивает до 4 МБ).
- `vault/firmwares/ecu/bench/dflash.bin` — **активный DFlash** (256 КБ; `read_dflash_with_bases` находит именно его).
  `8V0906264H__0005.eep` (192 КБ) сам по себе НЕ подхватывается (размер `0x30000` не в списке `[0x40000, 0x18000]`);
  его содержимое уже скопировано в `dflash.bin` скриптом `dflash.ps1`. Правка пробега идёт в `dflash.bin`.

## Проверка

- `cargo test -p simemu-cli --lib uds::` — проходит (в т.ч. `interprets_mileage_rid_295b`).
- Живая: `simemu studio` → вкладка диагностики → «Пробег ЭБУ» → «Прочитать» / включить авто-опрос;
  значение должно появиться после первого ответа `62 29 5B`.

## Правила (AGENTS.md)

- Zero-Patch / Zero-Fake-Logic: читаем только готовый ответ прошивки по UDS `0x22`, ничего не пишем в код/RAM;
  значение пробега — решение прошивки.
- Статический реверс (если понадобится) — через MCP `rea`, не голым rizin/objdump.
- Доказательность: выводы с источником (адрес/FR p.N/`ev_…`); нет источника → «не проверено»/`UNVERIFIED`.
