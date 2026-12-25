# Dokument projektowy: postać, sterowanie, walka, zasoby

Echoes of Astoria · wersja zunifikowana · stan na 21.12.2026

Źródła: dokument ruchu i walki (przesłany 21.12), decyzje z rozmów z 21.12, zadania etapu 1 (scalone z tym dokumentem i z podziałem agentów, sekcje 11–12 podziału).

Ten dokument zastępuje wcześniejszy osobny dokument sterowania, usunięty z projektu 21.12. W razie sprzeczności z obecnym kodem obowiązuje ten dokument. Decyzje z 21.12 są w sekcji 6 (O1–O12 oraz stamina). Punkty otwarte są w sekcji 7 (O13–O19). Blokery B1–B14 są w sekcji 8, zakres poza etapem 1 w sekcji 9. Wartości niezatwierdzone nie wchodzą do kodu, dopóki nie zostaną potwierdzone.

## Styl i inspiracje

- Stylizacja gry: Oblivion, Dark Messiah i Blade of Darkness.
- Ogólny styl graficzny: low poly.
- Low poly oznacza małą liczbę poligonów, a nie płaskie cieniowanie. Modele mają mało trójkątów, ale zachowują gładkie cieniowanie (smooth shading): normalne wygładzone w Blenderze, bez flat shading i bez twardych krawędzi na całym modelu. Tam, gdzie potrzebna jest ostra krawędź (np. ostrze), dopuszczony jest podział normalnych.
- Inspiracja materiałowa: arkusz 15 tekstur budynków dark fantasy (ściany i mury, dachy, konstrukcje i detale), każda z własną paletą kolorów (`assets/concepts/tekstury_budynkow_arkusz.png`). Źródłem wyglądu budynków, także w klasztorze Ala Sol, są te materiały.
- Inspiracja materiałowa postaci: atlas 9 tekstur skóry dark fantasy (`assets/concepts/tekstury_skory_atlas.png`): znoszona brązowa, nabijana ćwiekami, zszywana i łatana, ciemna natłuszczona, szorstki zamsz, pikowana, popękana, plecione pasy, pobliźniona. Źródło wyglądu skórzanych elementów strojów (bandyci, łotrzy, zbiry).
- Realizm w low poly (decyzja użytkownika 23.12): gra ma wyglądać realistycznie, ale zostaje przy low poly. Realizm budują światło, cienie, oświetlenie globalne, mgła, tonemapping, korekcja koloru, materiały PBR, wilgoć i detal tekstur, oraz (decyzja użytkownika 23.12, po „mapy normalne niewiele dają”) odrobinę gęstsze siatki tam, gdzie daje to widoczny detal: sylwetka, fazowane krawędzie, krągłości, twarze, dłonie, fałdy, odłupania skał. Budżety ok. 1,5 × wcześniejszych, obowiązkowe LOD.
- Cel: spójny styl dark fantasy. Materiały, kolory i stopień zużycia (zwietrzenie, mech, sadza, rdza) mają być z jednej rodziny. Nowe assety dopasowujemy do palety tych tekstur, a nie do osobnych referencji.

## 1. Postać

- Punkty życia według tabeli skalowania HP (`data/hp_table.json`, zadanie Z1.5). Bohater: HP(L) = 150 + 28,13 · ln(L!), poziomy 1–60, na poziomie 60 ok. 5457 HP.
- Stamina: 100 na starcie.
- Regeneracja staminy: 10 na sekundę. Odliczanie bez akcji wynosi 3 s, a jeśli stamina spadła do zera, 5 s (decyzja z 21.12). Ciosy i uniki w oknie są dozwolone. Każda akcja (cios, unik, blok, ładowanie ciężkiego ataku) zaczyna odliczanie od nowa. Zastępuje wartości z kodu: 42 na sekundę, opóźnienie 0,42 s, po ataku 2,5 s.
- Koszty staminy (wartości startowe, zatwierdzone na razie 21.12, do strojenia w Godocie): unik 10, skok 6, lekki cios 12, ładowanie ciężkiego ataku 25 na sekundę, blok 10 na sekundę przy trzymaniu oraz 9 i 22 za przyjęty lekki i ciężki cios (wartości startowe, B46). Sprint (22.12) i przewrót (23.12) usunięte z gry. Lekki cios i ładowanie nie są w wyciągu z kodu, który mam, bo wyciąg pomija logikę staminy broni. Do sprawdzenia w pełnym pliku broni (O14).

### Cechy i progresja (Z1.7)

- Siedem cech, start od 10, maksimum 100.
- Przy kreacji 30 punktów do rozdania, najwyżej +15 do jednej cechy.
- Po każdym poziomie 10 punktów.
- Nazwy cech poza STR (we wzorze obrażeń) nie są jeszcze w dokumentach (O19).

## 2. Sterowanie (widok FPP)

- Kamera: FPP, także do walki wręcz (decyzja z 21.12).
- Rozglądanie: mysz teraz, pad w późniejszym kroku.
- Ruch: W, S, A, D, czyli do przodu, do tyłu, w lewo i w prawo.
- Blok: Shift (przytrzymanie). Parry: wciśnięcie Shift najwyżej 0,25 s przed trafieniem, idealne do 0,15 s. Skok: Spacja. Interakcja: F.
- Jedna prędkość chodu (5,2 m/s), bez biegu i sprintu.
- Przełącznik kursora: Tab, tymczasowo. Zwalnia mysz z gry, potrzebny do menu, wyjścia z okna i testów. Do zmiany, jeśli nie zagra. Użytkownik nie jest co do niego w pełni przekonany (21.12).
- Atak: LMB to lekki atak, RMB to ciężki atak (z wyjątkiem sztyletu, sekcja 3). Parry: Shift w oknie przed trafieniem (zob. wyżej); dawne parry po akcji ataku nadal działa. Klawisz zmiany broni: do ustalenia (O17).

### Unik (Alt)

- Alt + W: unik do przodu
- Alt + S: unik do tyłu
- Alt + A: unik w lewo
- Alt + D: unik w prawo
- Alt bez kierunku: unik do tyłu

Unik: nietykalność przez pierwszą 1/3 czasu.

### Przewrót

Przewrót usunięty 23.12 (decyzja użytkownika). Drugi Alt to drugi unik (próg 50%, B13).

## 3. Walka

### 3.1 Wzór obrażeń (zatwierdzony 21.12, przywrócony 23.12)

- DMGₙ = A × B + Cₙ
- A = A₀ broni. U nie wchodzi do A.
- B = 1 + (3·STR + 2·U) / 384, osobno dla 1H i 2H.
- Cₙ = K × (n − 1), gdzie K = S / √AS (S to klasa władania bronią 1–5, AS to szybkość broni). Wariant bez √AS obowiązywał tylko przez część 23.12; decyzją użytkownika wrócił √AS.
- Strefy dystansu usunięte.
- Ciężki atak: 1,5 × (A × B) + Cₙ. Cₙ bez mnożnika (decyzja z 21.12).

### 3.2 Typy ataków

**Lekki atak (LMB)**
- zużywa staminę od razu,
- zadaje podstawowe obrażenia według wzoru z 3.1.

**Ciężki atak (RMB), dla wszystkich broni poza sztyletem**
- wymaga załadowania; przetrzymywanie zużywa staminę,
- puszczenie RMB wykonuje atak,
- wyczerpanie staminy podczas ładowania wykonuje atak automatycznie,
- liczy się jako jeden cios w combo,
- obrażenia: 1,5 × obrażenie bazowe (3.1),
- minimalny czas ładowania: 0,45 s; puszczenie przed tym czasem: nic się nie dzieje, stamina wraca,
- w trakcie ładowania chód jest wolniejszy (72% prędkości, do zatwierdzenia, O14),
- animacja zależy od broni (3.3 i sekcja 4).

Pchnięcie nie jest osobnym atakiem, tylko animacją ciężkiego ataku. Przełącznik stylu cięcia i pchnięcia został usunięty.

### 3.3 Typy broni

**Sztylety**
- zajmuje jeden slot w ekwipunku, ale zakładają się od razu dwa,
- LMB uderza naprzemiennie lewą i prawą ręką,
- RMB: seria czterech szybkich ciosów, w tempie szybszym niż dwa zwykłe zamachy. Każdy cios to krok combo (decyzja z 21.12),
- najmniejsze zużycie staminy.

**Miecz jednoręczny**
- LMB: ciosy (cięcie),
- RMB: ciężki atak, animacja pchnięcia,
- lekkie zużycie staminy.

**Miecz dwuręczny**
- LMB: ciosy (cięcie),
- RMB: ciężki atak, animacja pchnięcia,
- mocne zużycie staminy.

**Topór**
- LMB: ciosy,
- RMB: ciężki atak, zamaszysty cios od góry (decyzja z 21.12). Obecny kod robi dziabnięcie; do zmiany przy przepisaniu,
- ostrze zawsze skierowane do przodu względem kierunku ruchu,
- potężne zużycie staminy.

### 3.4 Dane broni (Z1.4)

- Bronie: Sztylet, Miecz 1H, Miecz 2H, Topór.
- Umiejętność U w zakresie 0–100, osobno dla 1H i 2H.
- Wartości bazowe A₀, S, AS i klasy S1–S5 pochodzą z System-walki.xlsx (B3). Brakujące wartości jako placeholder.
- Domyślne A₀ miecza dwuręcznego: 150 (wybór z 21.12; arkusz podaje środek przedziału 174,5). Edytowalne w Inspektorze (B10).

### 3.5 Combo i trafienia (Z1.3, Z3.2)

- Licznik combo n wraca do 1, gdy cios trafia innego wroga (inne ID) niż poprzedni.
- Chybiony timing daje słabszy cios, ale combo trwa.
- Każdy cios serii RMB sztyletu zwiększa n o jeden (O10).
- Hitboxy są aktywne tylko w oknach animacji. Trafienie zadaje obrażenia z cache i premii combo.

### 3.6 Parry (Z3.3)

- Okno: 150–250 ms przed trafieniem wroga. Bez osobnego klawisza (O12).
- Sukces: hitstop, obrażenia krytyczne, odrzut i krótką nietykalność (i-frames).
- Pudło: zwykłe obrażenia, bez dodatkowej kary.

### 3.7 Wrogowie (Z3.4, Z1.5)

- Kategorie wagi:
  - lekki: daleki odrzut, może trafić innych wrogów;
  - średni: ślizga się;
  - ciężki i boss: stagger i otwarcie na cios.
- HP wroga: HP(L) = 150 + 131,94 · ln(L!), poziomy 1–30. Na poziomie 30 ok. 10 000 HP.

## 4. Zasoby i broń w dłoni

Stan: zasady z decyzji 21.12. Nazwy kości i klipów oraz liczby poniżej nie są sprawdzone z plikiem. Sprawdzę je, gdy plik `.glb` będzie dostępny (O16).

### 4.1 Narzędzia

- Blender i GIMP są zainstalowane na komputerze użytkownika. Można ich w pełni używać do tworzenia tekstur (GIMP i Blender), modeli i animacji (Blender).
- Wymiana z projektem: modele i animacje w formacie `.glb` (Godot importuje go bez konwersji), tekstury w `.png`.
- Pobrane assety można edytować w tych programach, na przykład żeby dopasować punkt chwytu broni do dłoni.

### 4.2 Broń w dłoni postaci

- Broń jest przypięta do kości dłoni animowanego modelu postaci: prawa dłoń, lewa dłoń (nazwy kości z pliku, O16). Nie do niewidzialnego punktu przy kamerze.
- Każda broń ma w modelu punkt chwytu, czyli miejsce rękojeści. Rękojeść zostaje w dłoni przez cały ruch, także podczas zamachu i ładowania.
- Broń dwuręczna (miecz dwuręczny, topór) ma dwa punkty chwytu: prawy i lewy.
- W widoku FPP widać ręce postaci i broń. Ukrycie głowy modelu przed kamerą to propozycja (O15).

### 4.3 Ustawienie broni

- Miecz jednoręczny: prawa dłoń. Lewa wolna.
- Miecz dwuręczny: obie dłonie.
- Topór: obie dłonie (do potwierdzenia, O15).
- Sztylety: po jednym w każdej dłoni.

### 4.4 Animacje broni

- Animacje mają pochodzić z pobranego assetu. Czego w nim nie ma, dorabiamy w Blenderze (decyzja z 21.12, O9).
- Ruch broni wynika z animacji dłoni z pakietu ruchów, a nie z osobnego skryptu. Ostrze prowadzi zamach, rękojeść zostaje w dłoni.
- Miecz: klipy z pakietu.
- Topór i sztylety: klipy z pakietu, a brakujące dorobione w Blenderze. Topór potrzebuje klipu zamaszystego ciosu od góry.
- Chód, skok i unik pochodzą z tego samego pakietu, żeby postać i broń poruszały się razem.
- Brakujących klipów nie zastępujemy kodem.

### 4.5 Źródło animacji

- Zakładam, że pakiet ruchów to `AnimationLibrary_Godot_Standard.glb` (nazwa z kodu: `fpp_body_animator.gd`). Liczby klipów i kości nie są sprawdzone (O16).

## 5. Zasady implementacji

- Wejście tylko przez nazwy akcji z `project.godot`, bez zakodowanych klawiszy.
- Wartości niezatwierdzone (sekcja 7) zostają placeholderami z komentarzem `TODO(blocker: Bn)`, zgodnie z zadaniami.

- Źródło prawdy dla wzoru obrażeń: sekcja 3.1, Cₙ = K × (n − 1), K = S / √AS (decyzja użytkownika z 23.12, wieczór). Wzoru nie zmieniamy bez zgody.
- Obrażenia bazowe A × B przelicza się tylko przy zmianie broni lub progresji. Przy zwykłym ciosie liczy się tylko premia combo.
- Liczby w dokumentach z przecinkiem (28,13), w kodzie z kropką (28.13).
- Teksty dialogów i lore po polsku, UTF-8, w plikach CSV lub JSON, nie w skryptach.
- Logika walki i formuły jako czysty kod bez sceny, testowany osobno.
- Rzeczy z sekcji 9 (poza zakresem etapu 1) nie są implementowane.
- System-walki.xlsx zmieniamy tylko po zgodzie użytkownika (Z1.6).

## 6. Decyzje z 21.12 (rozstrzygnięte)

- **O1. Topór, RMB:** zamaszysty cios od góry. Dziabnięcie dla topora odrzucone.
- **O2. Sztylet, RMB:** seria czterech szybkich ciosów, w tempie szybszym niż dwa zwykłe zamachy. Kod tej serii nie ma.
- **O3. Minimalne ładowanie:** 0,45 s. Puszczenie przed tym czasem: nic się nie dzieje, stamina wraca.
- **O4. Przełącznik stylu:** usunięty. Zadania Z3.1 i B5 zamknięte.
- **O5. Kucanie:** nie wchodzi do gry (ActionRPG).
- **O6. Upadek:** obrażenia od upadku z wysokości 2 m (B7).
- **O7. Klawisze:** blok i parry Shift (23.12; wcześniej sprint), skok Spacja, interakcja F, przełącznik kursora Tab (tymczasowo).
- **O8. Combo w ciężkim ataku:** mnożnik 1,5 dotyczy tylko obrażeń bazowych; bonus combo Cₙ nie jest mnożony.
- **O9. Animacje:** z pobranego assetu; brakujące dorobić w Blenderze.
- **O10. Combo sztyletu:** cztery ciosy serii RMB to cztery kroki combo (n).
- **Regeneracja staminy (21.12):** 10 na sekundę. Odliczanie bez akcji: 3 s, a po spadku do zera 5 s. Każda akcja, w tym blok i ładowanie ciężkiego ataku, resetuje odliczanie. Szczegóły w sekcji 1. Koszty startowe z sekcji 1 zatwierdzone na razie.
- **O11. Alt + A, potem Alt + D:** dwa uniki, nie przewrót. Nieaktualne: przewrót usunięty 23.12.
- **O12. Parry:** bez osobnego klawisza; działa oknem czasowym przed trafieniem wroga (Z3.3).

## 7. Otwarte punkty (do potwierdzenia)

- **O13. 2x Alt bez kierunku.** Nieaktualne: przewrót usunięty 23.12.
- **O14. Czasy, prędkość i zasady staminy.** Niezatwierdzone:
  - unik: 0,40 s;
  - skok przy zerowej staminie: działa (z instrukcji, do potwierdzenia);
  - blok przy zerowej staminie: garda opada, ponowne uniesienie od 15 staminy;
  - ładowanie ciężkiego ataku: chód 72%.
- **O15. Topór dwuręczny i ukrywanie głowy modelu.** Propozycje z sekcji 4.
- **O16. Kości, klipy i liczby z pakietu.** Do sprawdzenia po odczytaniu pliku `.glb`.
- **O17. Klawisz zmiany broni.** Zadanie Z0.2 wymaga go w InputMap, a dokument go nie podaje. Do ustalenia (B14).
- **O18. Nietykalność podczas uniku i przewrotu.** Czas nie jest podany w dokumentach (Z2.3). Do ustalenia.
- **O19. Nazwy siedmiu cech.** Poza STR nazwy nie są w dokumentach (Z1.7). Do ustalenia.

## 8. Blokery (B1–B14)

Blokery są oznaczane w kodzie jako `TODO(blocker: Bn)`. Stan z 21.12.

| ID | Sprawa | Stan | Blokuje |
| --- | --- | --- | --- |
| B1 | Język skryptów | zamknięte: GDScript | cały kod |
| B2 | Wzór obrażeń z √AS | zamknięte 21.12 (K = S / √AS); 23.12 na krótko porzucony i przywrócony | etap 1, fazy 1 i 3 |
| B3 | Skąd A, S, AS i klasy S1–S5 | otwarte: odczyt z System-walki.xlsx, brakujące jako placeholder | faza 1 |
| B4 | Strefy dystansu | zamknięte: usunięte | faza 1 |
| B5 | Wariant A (cięcie i pchnięcie jednym przyciskiem) | zamknięte 21.12 (O4) | faza 3 |
| B6 | Wróg w locie | otwarte; domyślnie pasywny | faza 4 (odłożona) |
| B7 | Próg upadku | zamknięte 21.12: 2 m (O6) | faza 2 |
| B8 | Źródła tekstów dialogów i lore | otwarte: pliki do dostarczenia w repo | faza 5 (odłożona) |
| B9 | Skala ciężkiego ataku | zamknięte 21.12: 1,5 × A × B, Cₙ bez mnożnika (O8) | fazy 1 i 3 |
| B10 | Domyślne A₀ miecza dwuręcznego | 150 (wybór z 21.12), edytowalne | faza 1 |
| B11 | Alt + A, potem Alt + D | zamknięte 21.12: dwa uniki, nie przewrót (O11) | faza 2 |
| B12 | Klawisz parry | zamknięte 21.12: bez klawisza (O12) | faza 3 |
| B13 | Koszty staminy | regeneracja zatwierdzona; koszty startowe na razie; lekki cios i ładowanie do sprawdzenia (O14) | faza 2 |
| B14 | Klawisz zmiany broni | otwarte (O17); placeholder bez klawisza | faza 0 |

## 9. Poza zakresem etapu 1

Nie implementujemy w etapie 1:

- Łuk.
- Magia i szkoły (Ogień, Światłość, Cień, Krew, Enderol). Decyzja z 21.12: magia odłożona na później. Kod i zasoby magii usunąć z bieżącej wersji, bez kasowania dokumentacji.
- Timing Wheel i źródła obrażeń w czasie (Płomienie, Jadowe Ukąszenie, Wyssanie, Odbicie Łusek).
- Ekwipunek, crafting, sklepy i ekonomia.
- Zapis gry i checkpointy poza jednym punktem startu.
- Otwarty świat, nawigacja i szybka podróż.
- Rada 10, pełne drzewka dialogów, reputacja kultów.
- Regeneracja Akaii i rasy poza ludźmi.
- Audio poza placeholderami.

Kryteria zakończenia etapu 1 są w podziale agentów (sekcja 6).
