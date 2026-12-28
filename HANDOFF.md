# HANDOFF — «оракул» на дашборде Studio: пробег (`0x295B`) + VIN (`0xF190`) + иммо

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

4. **`crates/simemu-cli/src/studio/immo_keys.rs`**
   - `ImmoCopy` (канал/копия/адрес/VIN/data_ctr/state_ctr/active/last) + `immo_copies()` — все журнальные копии
     каналов 6/7/8, отсортированы по (канал, адрес); тест `immo_copies_list_every_instance_with_its_role`.
5. **`crates/simemu-cli/src/studio/session.rs`**
   - `ImmoStats`: `k0/power_class/id_kombi/id_partner/vin` (иммо-идентичность из DFlash), `copies`
     (копии 6/7/8), `engine_released` (флаг «Пуск разрешён» из RAM).
   - `immo_identity()`, `immo_copies_summary()`, `refresh_immo_released()` (SC8S50 `0xD0010428`; другие box — UNVERIFIED).
6. **`scripts/prep_donor.ps1`** — подготовка донора в один шаг (UID→`sboot.bin`, `.eep`→`dflash.bin`).
7. **`docs/SIMOS18_MILEAGE_VIN_ORACLE.md`** — инструкция-«оракул» (доноры, `$295B`/`$F190`, порядок загрузки).
8. **Фильтр таблицы копий 6/7/8** (`diag.js` + `styles.css`): по умолчанию показываются только копии,
   которые использует ЭБУ (`active` по счётчику + `last` по адресу); чекбокс «показать все (N)» — все копии.
   JS: глобальный `IMMO_COPIES_ALL`, классы строк `key`/`nonkey`, CSS `.key-only .nonkey{display:none}`,
   делегированный слушатель `change` на `#immo-copies` (переключает класс без перерисовки).
9. **Счётчики прошивки (RID `0x0407`/`0x0408`)** в «мини-ODIS»: `uds.rs` (`prog_attempts`/`prog_success` +
   `*_raw`, `decode_prog_counter` — **16-бит big-endian**, берёт младшие 16 бит; ветки `interpret`, unit-тест
   `interprets_prog_counters_rid_0407_0408`), `session.rs` (сервис `odis` читает 4 RID: `F190`→`295B`→`0407`→`0408`),
   `diag.js` (строка «Программирование (счётчики)» + сырой hex ответа). Формат VERIFIED-T: счётчик 16-бит BE,
   в ответе продублирован **5 раз** (`02 58 ×5` = 600, `01 2C ×5` = 300; `00 01 00 01` = «1» в двух половинах —
   u32-декод ошибочно давал 65537).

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

Готовые доноры (локально):
- `vault/firmwares/1/` — `8V0906264H__0005` (**SC8O40**), UID `44 80 05 …`;
- `vault/firmwares/2/` — `3G0906264___0002` (**SC8O20**), UID `44 80 85 …`.

## Ключевые находки

1. **Выбор «активной» копии иммо.** Прошивка (FEE) берёт **последнюю по адресу** копию каждого канала 6/7/8,
   а **не** максимальную по счётчику. Мой `simos18_wfs5_partner` / `immo_copies::active` пока берёт
   «max по счётчику по всем копиям» — **неверно**. Подтверждено тестом владельца на Simos12.
   → исправить (см. «Открытые задачи»).
2. **Коммерческий редактор пишет новый VIN/K0 с МЕНЬШИМ счётчиком** (`state 24040` < «активной» `24093`) и в
   область **выше DF0** (`0x2F000`) — поэтому запись «проигрывает» по счётчику и не видна. Отсюда `0xF190`
   показывает новый VIN (`TMB…`), а иммо-панель — старый (`WVW…`).
3. **Донор = SC8O20, код = SC8O40.** `3G0906264___0002` = box **SC8O20**; загрузочный код — `FL_8V0906264H__0005.bin`
   (SC8O40). FEE/DFlash у них одинаковый → чтение VIN/пробега из DFlash работает; отличаются только CAL и адреса RAM.
4. **Пробег читается по UDS `0x295B`** (ответ прошивки), а не парсится из DFlash. Записи пробега («7 копий»)
   **не локализованы** — для редактирования пробега их надо найти (отдельный RE).
5. **Подтверждение владельцем (новый заводской дамп):** у каждого канала 6/7/8 «активная по счётчику» копия
   **совпадает** с «последней по адресу» (канал 6 → копия 55, канал 7 → 96, канал 8 → 81). В дампе, правленном
   коммерческим редактором, они **разошлись** (2 «активные» копии), и машина с этим дампом **не завелась + горит
   ошибка иммобилайзера**. Вывод: прошивка выбирает последнюю по адресу, а редактор нарушил инвариант
   «последняя = самая новая по счётчику» → иммо сломалось.

## Открытые задачи

1. **Исправить выбор копии** в `simos18_wfs5_partner` + `immo_copies::active`: «последняя по адресу» в каждом
   канале → «max data-счётчик» среди трёх каналов (как у прошивки). Ждём ответ владельца (завелась/нет).
2. **Адрес флага «Пуск разрешён»** для SC8O40 (и SC8O20/SC8O30/SC8H83) — найти через REA/сигнатуру
   (аналог SC8S50 `0xD0010428`).
3. **Записи пробега в DFlash** (7 копий) — локализовать (канал/формат/CRC/шифрование) и добавить показ
   (аналог таблицы копий иммо).

## Дампы для теста (локально, вне git)

- `vault/firmwares/ecu/bench/8V0906264H__0005.bin` — **4-МБ загрузочный код** (SC8O40, из `FL_…H__0005`).
- `vault/firmwares/ecu/bench/sboot.bin` — SBOOT с UID донора (`0x14200`).
- `vault/firmwares/ecu/bench/dflash.bin` — **активный DFlash донора** (256 КБ, дополнен из `.eep`).
- Доноры: `vault/firmwares/1/` (SC8O40), `vault/firmwares/2/` (SC8O20).

## Проверка

- `cargo test -p simemu-cli --lib uds::` — 11 passed (в т.ч. `interprets_mileage_rid_295b`, `interprets_vin_rid_f190`).
- `cargo test -p simemu-cli --lib immo_keys::tests::immo_copies_list_every_instance_with_its_role` — ok.
- Живая: `$env:SIMEMU_IMMO="dump"; $env:SIMEMU_KEEP_ECU_DFLASH="1"; cargo run --release -- studio` → вкладка
  диагностики → «Мини-ODIS (пробег + VIN)» + «Иммобилайзер WFS5» (данные иммо + «Пуск разрешён» + таблица копий).

## Правила (AGENTS.md)

- Zero-Patch / Zero-Fake-Logic: читаем только готовый ответ прошивки по UDS `0x22`, ничего не пишем в код/RAM;
  значение пробега — решение прошивки.
- Статический реверс (если понадобится) — через MCP `rea`, не голым rizin/objdump.
- Доказательность: выводы с источником (адрес/FR p.N/`ev_…`); нет источника → «не проверено»/`UNVERIFIED`.
