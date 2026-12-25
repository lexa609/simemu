# HANDOFF — «мини-ODIS» на дашборде Studio: пробег (`0x295B`) + VIN (`0xF190`)

> Задание для агентов/контрибьюторов. Читать вместе с `AGENTS.md` (§2 Zero-Patch / Zero-Fake-Logic, §2.3 REA).
> Задача и статус по состоянию на момент записи этого файла.

## Цель

Вывести на дашборд Studio (SIMOS18.1, TC1791) два поля, читаемых **по UDS ровно как ODIS**:
- **пробег** — RID **`0x295B`** («Fahrleistung» / общий пробег);
- **VIN** — RID **`0xF190`** (паспорт ЭБУ / идентификация, 17 ASCII).

Это нужно, чтобы по дашборду сверять результат внешнего редактора (намотка пробега / перенос VIN, запись в DFlash):
отредактировали DFlash → загрузили в simemu → увидели на дашборде те же значения, что показал бы ODIS.

## Что такое `$295B`

`$295B` = **UDS RID `0x295B`** («Fahrleistung» / общий пробег, FR-имя `vhmd`). Это диагностический
идентификатор, а не калибровка/RAM-адрес (в `definitions/*.json` его нет). Запрос и ответ:

```
запрос:  22 29 5B          (ReadDataByIdentifier 0x295B)
ответ:   62 29 5B <data>   (положительный; <data> = значение пробега)
```

`$F190` = **UDS RID `0xF190`** (VIN, 17 ASCII символов):

```
запрос:  22 F1 90          (ReadDataByIdentifier 0xF190)
ответ:   62 F1 90 <17 ASCII>  (положительный; 17 байт VIN)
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
   - В `UdsStatus` добавлены поля `mileage_raw: Option<u32>`, `mileage_km: Option<f64>`, `vin: Option<String>`
     (сериализуются, уходят в `GET /api/state` автоматически).
   - `decode_mileage(&[u8]) -> Option<(u32, f64)>` — разбор `data` ответа (big-endian `u32`, допускается 2 байта).
   - `decode_vin(&[u8]) -> Option<String>` — 17-символьный ASCII VIN.
   - В `interpret()` добавлены ветки `[0x62, 0x29, 0x5B, d @ ..]` (пробег) и `[0x62, 0xF1, 0x90, v @ ..]` (VIN).
   - В `job_on()` сохранение `mileage_raw`/`mileage_km`/`vin` между запросами (как `coding`/`routine_status`).
   - Методы `UdsClient::read_mileage()` (`22 29 5B`) и `UdsClient::read_vin()` (`22 F1 90`).
   - Unit-тесты `interprets_mileage_rid_295b` и `interprets_vin_rid_f190`.
2. **`crates/simemu-cli/src/studio/session.rs`**
   - В `uds_request()` добавлены сервисы: `"mileage"` (`22 29 5B`), `"vin"` (`22 F1 90`) и `"odis"`
     (job из двух запросов: `22 F1 90` → `22 29 5B`, лейбл `ReadDataByIdentifier 0xF190,0x295B (ODIS)`).
3. **`crates/simemu-cli/src/studio/assets/diag.js`**
   - i18n-строки (`odis`, `vin`, `mileage`, `mileage_raw`, `odis_read`, `odis_auto`, `odis_none`, `odis_tip`).
   - Секция «Мини-ODIS (пробег + VIN)» в панели UDS (только ECU): кнопка «Прочитать (VIN + пробег)» (сервис `odis`),
     чекбокс авто-опроса каждые 2 с (`AUTO_MIL`), поля VIN + пробег (км + raw hex).
   - `milTick(s)` — авто-опрос `odis` (VIN + пробег); рендер в `renderUds`.
   - `UDS_SHOW`-guard расширен, чтобы авто-опрос не затирал ручные ответы тестера.

JS-ассеты внедряются через `include_str!` в `crates/simemu-cli/src/studio/assets.rs` (отдельного шага сборки JS нет).

## Формат `0x295B` (закрыто)

- `0x295B` в таблице DID SC8O40 = `len=3`, **3-байтовый big-endian**, **масштаб 1 км/бит** (VERIFIED-T:
  raw `75186` ≈ пробег донора `75174` км). Разбор в `decode_mileage`.
- `0xF190` (VIN) — динамический DID (`len=0`, `kind=4`), 17 ASCII.

## Известная ловушка с дампами combiloader

- 3-МБ BSL/combiloader-дампы содержат только **CAL + UID + иммо (DFlash)**, но **без CBOOT/ASW**
  (нули на `0x1C000`/`0x40000`) → они **не загружаются** (ЭБУ зависает в SBOOT). Для загрузки нужен
  полный 4-МБ образ (`FL_8V0906264H__0005.bin`: CBOOT `E8 CA 01 80` + ASW + CAL).
- Донорский DFlash зашифрован родным UID донора; чтобы его прочитать, нужен SBOOT с **донорским UID**
  (создаётся из `rom/sboot.bin` + патч `0x14200` на UID донора → `vault/firmwares/ecu/bench/sboot.bin`),
  и `SIMEMU_IMMO=dump` (чтобы читать реальный VIN, а не лабораторный `LABEMU…`).

Рабочая комбинация для «оракула» (пробег + VIN донора):
- PFlash = полный 4-МБ `FL_8V0906264H__0005.bin` (код);
- SBOOT = `rom/sboot.bin` + UID донора (`0x14200`);
- DFlash = донорский `.eep` (дополнен до 256 КБ);
- запуск: `$env:SIMEMU_IMMO="dump"; simemu studio`.

## Как добавить ещё один донорский дамп (другую прошивку) для тестов

Каждый донор = его combiloader-дамп (PFlash `.bin` 3 МБ с UID + DFlash `.eep` 192 КБ). Чтобы
посмотреть его VIN/пробег в studio, нужно собрать ту же комбинацию, что и выше. Скрипт
`scripts/prep_donor.ps1` делает это за один шаг:

```powershell
# 1. Подготовить bench/ из донорского дампа (извлекает UID → sboot.bin, дополняет .eep → dflash.bin)
.\scripts\prep_donor.ps1 "vault\firmwares\2\3G0906264___0002_(Immo_data_12-18).bin" "vault\firmwares\2\3G0906264___0002(Immo_data_12-18).eep"

# 2. Положить загрузочный 4-МБ код (если его ещё нет в bench/)
Copy-Item "vault\firmwares\1\FL_8V0906264H__0005.bin" "vault\firmwares\ecu\bench\8V0906264H__0005.bin" -Force

# 3. Запустить (dump-режим — читать реальные данные донора, а не лабораторную привязку)
$env:SIMEMU_IMMO="dump"
cargo run --release -- studio
```

Порядок загрузки в studio (`paths.rs`): PFlash `8V0906264H__0005.bin` из `bench/`, SBOOT `sboot.bin`
из `bench/` (иначе `rom/sboot.bin`), DFlash `dflash.bin` из `bench/` (иначе `rom/dflash.bin`).

Готовые доноры (локально): `vault/firmwares/1/` (`8V0906264H__0005`, UID `44 80 05 …`) и
`vault/firmwares/2/` (`3G0906264___0002`, UID `44 80 85 …`).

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

- `cargo test -p simemu-cli --lib uds::` — проходит (в т.ч. `interprets_mileage_rid_295b` и `interprets_vin_rid_f190`).
- Живая: `simemu studio` → вкладка диагностики → «Мини-ODIS (пробег + VIN)» → «Прочитать» / включить авто-опрос;
  VIN и пробег должны появиться после ответов `62 F1 90` / `62 29 5B`.

## Правила (AGENTS.md)

- Zero-Patch / Zero-Fake-Logic: читаем только готовый ответ прошивки по UDS `0x22`, ничего не пишем в код/RAM;
  значение пробега — решение прошивки.
- Статический реверс (если понадобится) — через MCP `rea`, не голым rizin/objdump.
- Доказательность: выводы с источником (адрес/FR p.N/`ev_…`); нет источника → «не проверено»/`UNVERIFIED`.
