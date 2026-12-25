# Enemies: wrogowie, grupy i pojawianie się na mapie

Status: tekst użytkownika z 23.12.2026, z decyzjami z sekcji 7 i 10. Koordynator dopisał rozstrzygnięcia z 23.12 (sekcja 10) i stan wdrożenia (sekcja 11). Kolejność prac: 1) znaczniki wrogów na mapie (zrobione 23.12), 2) walka i detale, 3) questy.

## 1. Punkt wyjścia

Stan opisany przez użytkownika. Część punktów jest już nieaktualna, zob. sekcja 11.

- **AI „Rush”:**
  - działa na świecie (`world.tscn`, `start_region.tscn`, zarządca powstaje po uruchomieniu gry) i na arenach (pentagram, arena treningowa, `director.spawn_at`);
  - rekord to pojedynczy wróg z numerem stada (`pack`);
  - stada są losowe, po 2–6 wrogów;
  - ustawienia w `ai_enemies.json`: total 12, max_active 64, aktywacja 110 m, chowanie 150 m, poziomy 5–10.
- **Aktywna scena:** `scenes/world/world_map.tscn`, 200 × 200 m (od −100 do +100 m), mury graniczne na ±101,5 m.
- **Filmik z 23.12:** wieś z kościołem i wiatrakiem, pola, las, wzgórza, noc, ciemna bryła (prawdopodobnie jaskinia).
- **Osady:** 19 osad ze 116 NPC to dane starej sceny.
- **Brak miejsc:** na `world_map` nie ma miejsc dla Straży (zamki) ani osobnej sceny jaskini. Jaskinia J-17 jest w `start_region`.
- **Kody lokacji:** M-01–M-12, Z-01–Z-06 i J-01–J-30 z poprzedniej mapy nie istnieją.

## 2. Zasada: bez odradzania

- Pokonany wróg zostaje pokonany, dopóki gracz żyje.
- Po śmierci gracza pokonani wracają (reset). Decyzja 23.12.
- Żywa grupa oddalona od gracza wraca na posterunek i zachowuje HP członków.

## 3. Pojawianie się

- **Odłożone:** limity odległości, budżet 64 aktywnych i tryb dystansowy.
- **Wyzwalacz (`Area3D`):** obozy, areny i wejścia do jaskiń. Wrogowie pojawiają się w znacznikach.
- **Nowe patrole:** dochodzą z czasem, z rezerwy na strefę. Mogą pojawiać się silniejsi przeciwnicy (decyzja 23.12).

## 4. Szablony grup

Skład z istniejących typów wrogów, bez nowych stworzeń.

| Szablon | Gdzie | Skład | Zachowanie |
|---|---|---|---|
| Patrol | drogi i pola poza osadami | 2–3, lekkie i średnie | chodzi między 2–3 punktami |
| Obóz | przy drogach i w lasach | 3–5, jeden ciężki | śpi, budzi się od walki w pobliżu |
| Straż | zamki w nowej scenie | 4–7 | stoi na posterunkach |
| Jaskinia | jaskinie w nowej scenie | 5–8, boss w części | zostaje w środku |
| Samotnik | pustkowie | 1, ciężki | stoi i czeka |
| Fala | arena fal (Z4.5, Z6.1) | 7 | wyzwalacz przy wejściu |

## 4a. Klasy wrogów (archetypy)

Źródło: plik „Klasy przeciwników” z 23.12.

- **Bandit** (harcownik, dystans i zwarcie):
  - uzbrojenie: kusza i krótki miecz;
  - zaczyna ostrzałem, przy zbliżeniu dobywa miecza i unika;
  - mechaniki: Zdolna ręka, Celne oko, Odkryta słabość (+15% obrażeń po chybieniu gracza w zwarciu);
  - słabość: niska Budowa, tarcza z Deflektorem.
- **Rogue** (flankujący skrytobójca):
  - uzbrojenie: jeden sztylet w prawej ręce (decyzja użytkownika 24.12);
  - krąży za plecami gracza;
  - mechaniki: Obserwacja (+10% w plecy), Rozcięcie i Głębokie cięcie (krwawienie 1–2% maks. zdrowia gracza na sekundę), Bezlitosny (+15% wobec gracza pod negatywnym efektem), Śmiertelny cios (+25% z krytyków);
  - słabość: mała pula zdrowia, brak redukcji, podatny na kontrolę tłumu.
- **Thug** (pierwsza linia, tank):
  - uzbrojenie: dwuręczny topór;
  - wolne, wyraźnie sygnalizowane zamachy;
  - mechaniki: Twarda skóra i Zahartowany (redukcja fizyczna), Niezłomność (poniżej 25% zdrowia +15% redukcji), Twardziel i Hart ducha (mniej ogłuszenia, powalenia i spowolnienia);
  - słabość: powolne ataki, niska odporność na żywioły, wysoka podatność na krwawienie.

**Skład w szablonach:**
- Patrol: Bandit i Rogue.
- Obóz: Thug oraz Bandit lub Rogue.
- Straż: mieszanka wszystkich trzech.

**Kontra:**
- Bandit: zwarcie i uniki.
- Rogue: kontrola tłumu i ochrona pleców.
- Thug: krwawienie, żywioły i uniki.

## 4b. Prędkość ruchu klas

W to prędkość chodu gracza, czyli 5,2 m/s (zatwierdzone). Bieg usunięty z gry (23.12), dla gracza i dla przeciwników.

| Klasa | Prędkość (chód) | Uwagi |
|---|---|---|
| Rogue | 1,0 × W | dorównuje graczowi, krąży za plecami |
| Bandit | 0,8 × W | utrzymuje dystans, przeładowuje w ruchu |
| Thug | 0,6 × W | ciężki, wolny, łatwy do skontrowania unikiem |

- Mechaniki klas z 4a istnieją jako perki gracza w `data/perks.json`. Wpięcie ich we wrogów należy do kroku 2.
- Przy wyższym poziomie wroga można dodać mały bonus prędkości (do ustalenia).

## 5. Poziomy

- **XP za zabicie** zależy od poziomu przeciwnika (decyzja 23.12).
- **Pasmo poziomu:** każda lokacja nowej sceny ma je w rekordzie. Pasmo dla nowych patroli i silniejszych przeciwników: do ustalenia.
- **Grupa:** poziom z pasma ±1. HP z `data/hp_table.json`.

## 6. Jaskinie

- **Wariant B:** osobna scena dołączana w tle (`load_threaded_request`). Decyzja 23.12.
- **Na mapie** widać tylko wejście.
- **Wejście** wyłącza spawnowanie zewnętrznych grup i uruchamia szablon Jaskinia ze znacznikami w środku.
- **Wyjście** wraca do znacznika przy wejściu.
- **Liczba jaskiń i ich format:** do ustalenia.

## 7. Decyzje (23.12)

1. Rekord to pojedynczy wróg.
2. XP za zabicie zależy od poziomu przeciwnika.
3. Nowe patrole dochodzą z czasem. Mogą pojawiać się silniejsi przeciwnicy.
4. Jaskinie: wariant B. Otwarte: liczba i format.
5. Pokonani po śmierci gracza wracają.
6. Kusza Bandyty już jest. Sprawdzić względem P1.
7. Ujednolicenie progresji zrobione. Do sprawdzenia w dokumentach.
8. Perki Wiary są tymczasowe, do testów.
9. Krwawienie zostaje w etapie 1.
10. U to Sprawność.
11. Limity odłożone. Kolejność: znaczniki, potem walka i detale, potem questy.

## 8. Powiązania

- Z4.2 (strefy), Z4.4 (AI wroga), Z4.5 i Z6.1 (arena 7 wrogów), Z5.5 (reset po śmierci).
- B6 (wróg w locie), B15 (ragdoll czy animacja śmierci).
- Dokument projektowy: sekcja 3.7 (kategorie wagi wrogów) i sekcja 10 (uwagi z testów 23.12).

## 9. Ustalenia z rozmowy 23.12

- Chodzi o pojawianie się grup na mapie, nie o odradzanie.
- Pole wyzwalające (`Area3D`) może uruchamiać grupę.
- Ponowne wejście nie przywraca pokonanych. Po śmierci gracza wracają.
- Jaskinie jako osobne wnętrza, na mapie tylko wejście.

## 10. Zachowanie wroga: obserwacja, ostrzeżenie, atak (decyzja 23.12)

AI „Rush” ściga gracza od razu. To zmieniamy.

Zapis użytkownika miał sprzeczność: CZUJNOŚĆ przy ≤ 3 m i ATAK przy < 3 m. Rozstrzygnięcie użytkownika z 23.12: większe strefy. Wartości startowe dobrał koordynator; wszystkie są do strojenia w `ai_enemies.json`, nie w kodzie.

Stany pojedynczego wroga:

1. **IDLE:** patrol, obóz albo posterunek. Wróg nie widzi gracza albo gracz jest poza zasięgiem obserwacji.
2. **CZUJNOŚĆ (gracz widoczny, dalej niż 12 m):** wróg obserwuje gracza, odwraca się w jego stronę i czeka. Nie rusza na gracza i nie atakuje.
3. **OSTRZEŻENIE (gracz w strefie 5–12 m dłużej niż T):** wróg przyjmuje bojową postawę, wyciąga broń i daje sygnał (dźwięk, animacja, okrzyk). Gracz może się wycofać.
4. **ATAK:** wróg rusza na gracza i walczy. Wchodzi w ten stan:
   - gdy gracz zbliży się na mniej niż 5 m;
   - gdy gracz nadal stoi w strefie ostrzeżenia po upływie T;
   - natychmiast po otrzymaniu obrażeń.

Wartości startowe:
- strefa ataku: < 5 m; strefa ostrzeżenia: 5–12 m; obserwacja: powyżej 12 m, w zasięgu wzroku;
- T = 10 s (zakres 5–10 s).

Pozostałe zasady:
- **Wycofanie:** wyjście gracza poza strefę ostrzeżenia przed upływem T zeruje licznik. Wróg wraca do CZUJNOŚCI albo IDLE.
- **Ponowne zauważenie** (decyzja 23.12): gdy gracz wróci do strefy ostrzeżenia, wróg zauważa go od razu, a licznik T liczy od zera.
- **Grupa:** gdy jeden członek wchodzi w OSTRZEŻENIE, cała grupa (`pack`) przechodzi do OSTRZEŻENIA. Atak jednego członka wciąga resztę stada.
- **Kusznik:** strzelanie z dystansu zaczyna się dopiero w stanie ATAK.
- **Areny** (pentagram, arena treningowa) mają zostać bez tej sekwencji (od razu ATAK). Do potwierdzenia przez użytkownika.

## 11. Stan wdrożenia (koordynator, 23.12)

- **Krok 1 zrobiony.** Na `world_map` jest 38 znaczników `ENEMY_<Klasa>_<nr>` w 15 grupach `LOK_*` (węzeł `Wrogowie`).
  - Szablony: Patrol, Obóz, Straż, Samotnik. Jaskinia i Fala są gotowe, ale nieużyte.
  - EnemyDirector działa z Terrain3D.
  - Na mapie świata nie ma odradzania. Po śmierci gracza wrogowie się resetują. Grupa oddalona od gracza wraca na posterunek z obecnym HP.
  - Prędkości według 4b obowiązują także na arenach (B142, zaakceptowane 23.12).
- **Wartości mapy świata:** aktywacja 75 m, chowanie 95 m, rezygnacja z pościgu 55 m od posterunku (B140, czeka na zatwierdzenie); „presja” wyłączona (decyzja 23.12). Zastępują 110 m i 150 m dla `world_map`.
- **Areny** (pentagram) zachowują własne odradzanie po 20 s.
- **Jeszcze niewdrożone:**
  - nowe patrole dochodzące z czasem (sekcja 3);
  - zachowanie z sekcji 10 (wdrażane 23.12: `scripts/ai/enemy_awareness.gd`);
  - perki klas we wrogach (krok 2);
  - jaskinie (wariant B).
- **Decyzje użytkownika z 23.12 (B141):**
  - przy klasztorze nie ma wrogów;
  - istnieje opuszczony fort z bandytami i niedźwiedziami;
  - topielce stoją przy jeziorach i stawach, ghule w jaskiniach;
  - potwory występują w grupach, tak jak bandyci. Liczebność grup to wartości startowe do zatwierdzenia.
- **world.tscn i HTerrain:** pomyłkowy plik `wolrd.tscn` przywrócono jako `world.tscn`. HTerrain jest usunięty z projektu (archiwum).

## Zapowiedzi dźwiękowe ataków (23.12.2026)
- Ludzie: `scripts/audio/telegraph_audio.gd`, dane `data/telegraph_audio.json`; dźwięk 0,25 s (lekki) lub 0,50 s (ciężki) przed trafieniem. Głosy z nagrań CC0 (`assets/audio/LICENCJE.md`), okrzyk przy ostrzeżeniu wrócił zgodnie z nowszym opisem.
- Potwory: `scripts/audio/monster_telegraph.gd`, warkot lub bulgot 0,50 s przed uderzeniem; przerwany atak milknie. Czas podaje `ArenaMonster.attack_telegraph`.
- Magistrala `Telegraf` przycisza `Muzyka` i `Otoczenie`; muzyki ani dźwięków otoczenia na tych magistralach jeszcze nie ma.
- Wskaźnik kierunku na ekranie: wyłączony (`game/accessibility/threat_indicator` w project.godot).
- Otwarte: lekkie ciosy mają zamach 50–180 ms, więc zapowiedź bywa krótsza (B46, w toku); odsłuch i ślepy test (`scenes/tools/telegraf_test.tscn`) wykonuje człowiek.
