# Stav účtu Gold Repeat

## Co aplikace očekává

Aplikace přijímá JSON soubor se stavem účtu přes tlačítko **Nahrát stav EA**. Struktura je popsána v `goldrepeat_status.schema.json`.

Soubor má obsahovat zejména:

- čas posledního zápisu a ID naposledy načtené konfigurace,
- režim účtu DEMO/LIVE a obchodní symbol,
- zůstatek, hodnotu účtu, použitou a volnou marži,
- otevřený a uzavřený výsledek a počet uzavřených obchodů,
- stav deseti Repeatů a historii uzavřených obchodů.

Nahraný soubor se ukládá jen v místním úložišti prohlížeče v telefonu. Aplikace sama účet MT4 nečte.

## Co chybí pro automatické živé údaje

V repozitáři není zdrojový kód existujícího EA Gold Repeat Bridge. Bez něj nemohu doplnit zápis stavových dat přímo do EA ani spolehlivě přiřadit obchody k jednotlivým Repeatům.

Automatický přenos z PC do telefonu navíc potřebuje soukromý zabezpečený kanál. Stav účtu se nebude zapisovat do veřejného souboru v tomto repozitáři.

Pro dokončení přímého propojení bude potřeba zdrojový soubor EA `.mq4` (nebo kompletní projekt), abych mohl přidat generování tohoto JSON a ověřit, jak EA označuje každý Repeat. Telefonní upozornění se nepřidávají.
