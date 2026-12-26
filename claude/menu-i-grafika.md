# Menu ESC, profile grafiki i optymalizacja (zlecenie użytkownika, 26.12.2026)

## Decyzje
- SSR tylko na wodzie, w shaderze wody (słowa użytkownika). W Environment SSR wyłączone. Bez ray tracingu.
- Wysokie = dzisiejszy wygląd i ustawienie domyślne. AgX i korekcja barw zostają we wszystkich profilach.
- Niczego z istniejących systemów nie usuwać; jakość zależy od profilu.

## Etapy
1. ✅ Woda: odbicia ekranowe w shaderze, spokojniejsze fale, ciemniejsza głębia. Wyłączone i Niskie: lekki shader bez odczytu ekranu, koszt jak stara woda. Wysokie +0,6–1,16 ms (cel 0,8 nieosiągnięty tylko przy dużej ilości wody w kadrze), Ultra do +1,52 ms. Kręgi topielca znów czytelne. Niesprawdzone: Windows (D3D12).
2. ✅ Menu ESC i zapis ustawień (autoload `UstawieniaGry`; test_pause_menu 8/8, test_graphics_settings 10/10). 🔄 Sprawdzenie wyglądu i kosztu profili. Zakres: menu ESC (Wznów, Ustawienia, Wyjdź), prawdziwa pauza, pięć profili (Wyłączone, Niskie, Średnie, Wysokie, Ultra), ustawienia ręczne (limit FPS 30/60/90/120/144/bez, V-Sync, skala renderowania, tekstury, cienie, zasięg, efekty, roślinność), zapis lokalny, przywracanie domyślnych, odporność na zły zapis. Ręcznych zmian nic nie nadpisuje, dopóki ktoś nie wybierze profilu.
3. ⏳ Audyt i optymalizacja całej gry, po etapach 1–2 oraz po futrze, włosach i wężoludziu.

## Zakres audytu (etap 3)
Główna mapa, środowisko, wszystkie aktywne shadery, światła i cienie, mgła, woda, roślinność, drzewa i LOD, postacie, futro, włosy, efekty walki, ragdoll. Cele: koszt GPU i CPU, zbędne wywołania rysowania, zbędne aktualizacje, obiekty poza kadrem, LOD, doczytywanie, VRAM, przycięcia przy kompilacji shaderów. Najpierw mechanizmy silnika, dopiero potem własne systemy. Pomiar przed i po każdej zmianie.

## Sprawdzenie
Menu, pięć profili i ich realny wpływ, przełączanie w trakcie gry, zapis po restarcie, mapa, zamek, jaskinia, błędy shaderów, walka i perfect block. Nic nie jest „naprawione” bez testu.

## Raport końcowy
Zmienione pliki; zoptymalizowane systemy; działanie każdego profilu; testy; nierozwiązane problemy; dalsze możliwości.

## Po zakończeniu
Scena startowa: `run/main_scene` = mapa świata, przywrócona 26.12 na prośbę użytkownika.
