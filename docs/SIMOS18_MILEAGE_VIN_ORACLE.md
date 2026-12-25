# SIMOS18.1 «оракул»: пробег ($295B) + VIN ($F190) + иммо на дашборде Studio

> Цель: после правки DFlash (намотка пробега / перенос VIN) загрузить образ в simemu и на дашборде
> увидеть те же значения, что показал бы ODIS. Это «мини-ODIS» для сверки работы редактора.
> Zero-Patch / Zero-Fake-Logic не нарушаются: симулятор только **читает** готовые значения прошивки
> по UDS `0x22` и расшифровывает NVM ровно так, как это делает сама прошивка.

## Что читаем

| Величина | UDS RID | Ответ | Формат |
| :-- | :-- | :-- | :-- |
| **Пробег** (Fahrleistung, `vhmd`) | `0x295B` | `62 29 5B <3 байта>` | 3-байтовый big-endian, **1 км/бит** (VERIFIED-T: raw `75186` ≈ пробег донора `75174` км) |
| **VIN** (паспорт ЭБУ) | `0xF190` | `62 F1 90 <17 ASCII>` | динамический DID (`len=0`, `kind=4`), 17 символов |
| **Иммо** (K0, B, ID_kombi, ID_ecu, VIN) | — | — | расшифровка каналов ECME 6/7/8 DFlash (`anvmcryptlight` + UID) |

Где в коде: `crates/simemu-cli/src/studio/uds.rs` (`decode_mileage`, `decode_vin`, `interpret`),
`crates/simemu-cli/src/studio/immo_keys.rs` (`simos18_wfs5_partner`), дашборд —
`crates/simemu-cli/src/studio/assets/diag.js` (блоки «Мини-ODIS» и «Иммобилайзер WFS5»).

## Два вида файлов (не путать)

| Файл | Что это | Роль |
| :-- | :-- | :-- |
| `FL_8V0906264H__0005.bin` (4 МБ) | **заводской сток** SC8O40: CBOOT + ASW + CAL, без UID | **код для загрузки** (загрузчик/программа/калибровка) |
| `8V0906264H__0005.bin` (3 МБ) | combiloader-дамп донора: UID + CAL + иммо | **данные донора** |
| `*.eep` (192 КБ) | combiloader-дамп DFlash донора: FEE + иммо + пробег | **данные донора** |

Сток сам по себе «тестировать» нельзя — в нём нет UID и донорского DFlash (нет реального VIN/пробега).
Он всегда используется как **код**, а VIN/пробег/иммо приходят из **донорского UID + DFlash**.

## Как добавить ещё один донорский дамп (другую прошивку)

Каждый донор = его combiloader-дамп: PFlash `.bin` (3 МБ, содержит UID на `0x14200` + CAL) и
DFlash `.eep` (192 КБ, содержит FEE + иммо + пробег). Скрипт `scripts/prep_donor.ps1` собирает
рабочую комбинацию за один шаг:

```powershell
# 1. Подготовить bench/ из донорского дампа:
#    - извлекает UID с 0x14200 → vault/firmwares/ecu/bench/sboot.bin (rom/sboot.bin + UID донора)
#    - дополняет .eep нулями до 256 КБ → vault/firmwares/ecu/bench/dflash.bin
.\scripts\prep_donor.ps1 "путь\к\донор.bin" "путь\к\донор.eep"

# 2. Загрузочный 4-МБ код (сток) — если его ещё нет в bench/
Copy-Item "vault\firmwares\1\FL_8V0906264H__0005.bin" "vault\firmwares\ecu\bench\8V0906264H__0005.bin" -Force

# 3. Запуск в dump-режиме (читать реальные данные донора, а не лабораторную привязку)
$env:SIMEMU_IMMO="dump"
cargo run --release -- studio
```

Порядок загрузки в studio (`crates/simemu-cli/src/paths.rs`):

1. PFlash `8V0906264H__0005.bin` из `vault/firmwares/ecu/bench/` (автоподстановка SBOOT, если он пуст);
2. SBOOT `sboot.bin` из `bench/` → иначе `rom/sboot.bin`;
3. DFlash `dflash.bin` из `bench/` → иначе `rom/dflash.bin`.

Затем в браузере (http://127.0.0.1:8080) → вкладка **«Диагностика»**:
- «Мини-ODIS (пробег + VIN)» → «Прочитать (VIN + пробег)» или авто-опрос;
- «Иммобилайзер WFS5» → данные иммо (VIN, K0, B, ID_kombi, ID_ecu).

## Известная ловушка: 3-МБ combiloader-дамп не загружается

Combiloader-дампы (3 МБ) содержат только **CAL + UID + иммо**, но **без CBOOT/ASW** (нули на
`0x1C000`/`0x40000`) → ЭБУ зависает в SBOOT и не отвечает на UDS. Поэтому код всегда берём из
полного 4-МБ стока, а данные — из донорского UID + DFlash.

Донорский DFlash зашифрован родным UID донора (`anvmcryptlight`, ключ = UID[0..8] с `0x80014200`).
Чтобы его прочитать, эмулируемый чип должен предъявить **тот же UID** — для этого `sboot.bin`
патчится на `0x14200` UID-ом донора. При несовпадении UID расшифровка даёт мусор и VIN читается
пустым (`FF` / «VIN blank (unprogrammed or DFlash UID mismatch)»).

## Как проверить масштаб пробега (если донор другой)

Сравни сырое значение (поле «сырое значение» `0x…`) с известным пробегом машины. Если
`raw = пробег_км` — масштаб 1 км/бит (текущий). Если `raw = пробег_км × 10` — поменяй в
`decode_mileage` (`uds.rs`) деление. Порядок байт по умолчанию big-endian (UDS).

## Ссылки

- `docs/SIMOS18_WFS5_RE.md` — иммо WFS5, `anvmcryptlight`, каналы ECME 6/7/8.
- `docs/SIMOS18_UDS_CBOOT_RE.md` §3.4 — таблица DID `0x800581F0`, сервис `0x22`.
- `docs/FIRMWARE_AND_BOOT_GUIDE.ru.md` — FEE/DFlash, приоритет SBOOT/DFlash.
- `HANDOFF.md` — краткая памятка по этой задаче.
