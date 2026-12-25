# Kierunek artystyczny postaci i przeciwników

Zlecenie użytkownika z 23.12: przeprojektować modele postaci i przeciwników. Obecny wygląd jest nieatrakcyjny. Cel to spójna, mroczna i wiarygodna oprawa dark medieval fantasy. Ten dokument uzupełnia sekcję „Styl i inspiracje” w `dokument-projektowy.md` i jest wspólnym punktem odniesienia dla wszystkich generatorów postaci.

## Zasady nadrzędne

- **Jeden świat.** Ponure średniowiecze, gotyk, dark fantasy, brutalizm, kraj wyniszczony wojną. Wszystko jest używane, naprawiane, brudne i zimne.
- **Tożsamość bez zmian.** Każda postać zachowuje funkcję, rolę, broń, klasę, zachowanie i czytelność w rozgrywce. Zmienia się tylko wygląd.
- **Low poly z gładkim cieniowaniem** (dokument projektowy). Mało trójkątów, wygładzone normalne, ostre krawędzie tylko tam, gdzie są zamierzone (ostrza, krawędzie płyt).
- **Bez plastiku.** Żadnych jednolitych, nasyconych kolorów (dotyczy też żółto-fioletowego manekina), żadnych gładkich, połyskliwych powierzchni bez zużycia i żadnych kreskówkowych proporcji.

## Proporcje i anatomia

- **Ludzie:** realistyczne proporcje, ok. 7–7,5 głowy wysokości. Barki i dłonie czytelne, dłonie z wyraźnymi palcami. Żadnych wielkich głów i dłoni.
- **Sylwetka zależy od roli:**
  - łotr: smukły, w kapturze, pochylony;
  - bandyta: średni, z płaszczem i kapeluszem albo kapturem;
  - zbir: masywny, szeroki w barkach, ale nie karykaturalny;
  - rycerz i straż: prostokątna, ciężka sylwetka;
  - pielgrzymi i mnisi: długie szaty, wąska, pionowa linia;
  - chłopi: proste ubrania, przygarbieni.
- **Rozpoznawalność:** każda klasa wroga ma rozpoznawalny cień z 20 m, w ruchu i w półmroku.
- **Twarze:** malowane półrealistycznie (styl atlasów użytkownika), z kośćmi policzkowymi, oczodołami, bliznami, zarostem i zmarszczkami. Skóra z ciepłym podtonem i rumieńcem na nosie i uszach, nigdy biała ani różowa plama.
- **Potwory** (ghul, topielec): anatomia zniekształconego człowieka, wiarygodna i odrażająca, a nie komiksowa. Długie kończyny, zapadnięte mięśnie, ślady rozkładu i wody.

## Bryła jak z jednego kawałka gliny (uwaga użytkownika 23.12)

- **Problem:** postacie wyglądają na złożone z doklejonych brył geometrycznych (prostopadłościany, walce, kule), a mają wyglądać na ulepione z jednego kawałka gliny.
- **Jedna ciągła siatka:** ciało i ubranie tworzą jedną spójną bryłę z płynnymi przejściami. Ubranie przylega do ciała i z niego wyrasta, rękaw przechodzi w rękawicę, kaptur w płaszcz, a pas wcina się w tunikę.
- **Bez prymitywów:** żadnych osobnych prymitywów wiszących na powierzchni. Sakwy, sprzączki i naramienniki mają być wtopione w bryłę, ze zmiękczonymi krawędziami i wspólnym cieniowaniem.
- **Metoda:** buduj formę jak rzeźbiarz, od dużych mas do małych. Pomocne narzędzia: metaballe lub siatka z voxel remesh, potem wygładzenie, decymacja do budżetu i wypalenie normalnych.
- **Detal:** pochodzi z modelowania przejść (fałdy, wcięcia, nabrzmienia), a nie z dokładania kształtów.
- **Zakres:** dotyczy wrogów, NPC, gracza i potworów.

## Materiały i paleta

- **Źródła palety:**
  - atlas skór: `assets/concepts/tekstury_skory_atlas.png`;
  - atlas twarzy i tkanin: `assets/concepts/wrogowie_twarze_tkaniny_atlas.png`;
  - arkusz budynków: `assets/concepts/tekstury_budynkow_arkusz.png`.

  Nowe kolory muszą pochodzić z tej rodziny.
- **Paleta:** zgaszone brązy, oliwkowe zielenie, popiele, ciemny granat, rdza, przybrudzona biel lnu. Akcenty tylko oszczędnie: matowe złoto na rycerzu, czerwień zaschniętej krwi.
- **Metal:** kute żelazo i stal z ciemnymi wgłębieniami i jaśniejszymi krawędziami (zużycie), rdzą w zagłębieniach i szorstkością ≥ 0,35. Brąz i mosiądz zaśniedziałe.
- **Tkaniny i skóra:** szorstkość ≥ 0,6, widoczny splot lub ziarno, szwy, łaty i postrzępione brzegi.
- **Brud:** gradient błota od stóp do kolan, kurz na fałdach, sadza i krew w miejscach logicznych. Okluzja wypalona w zagłębieniach (pod pasami, pod pachami, między płytami).
- **Świecenie:** tylko oczy potworów i żar. Postacie ludzkie nie świecą.

## Spójność techniczna

- **Wspólne zasoby:** jeden szkielet humanoidalny (UAL 1 / SkeletonProfileHumanoid) i jedna bazowa anatomia człowieka dla gracza, NPC i wrogów. Różnice daje strój i proporcje (skalowanie kości lub kształtu), a nie inny styl modelowania.
- **Biblioteki materiałów:** `materials/leather/` i `materials/fabric/`, później też metal i zbroje. Wszystkie postacie korzystają z tych bibliotek.
- **Budżety:**
  - człowiek: ≤ ok. 18 tys. trójkątów z bronią;
  - potwór: ≤ ok. 20 tys.;
  - ręce FPP gracza: ≤ ok. 9 tys.;
  - do tego automatyczne LOD.

  Budżety podniesione 23.12 (ok. 1,5 ×, „ciut gęstsze poligony dla detalu”). Dodatkowe trójkąty idą tam, gdzie widać detal: sylwetka, twarz, dłonie, fazy krawędzi zbroi, fałdy i grubość materiału, a nie w płaskie powierzchnie.
- **Sprawdzanie:**
  - zrzut porównawczy wszystkich postaci obok siebie w tym samym świetle (sala Ostrzy i plener `world_map`);
  - zbliżenia twarzy;
  - sylwetki na jednolitym tle (czytelność).

## Tekstury rysowane od nowa (decyzja użytkownika, 23.12)

- **Wszystkie tekstury powstają od nowa.** Koncepty i atlasy użytkownika są wyłącznie inspiracją: paleta, motywy, charakter powierzchni i rozkład detali.
- **Nie wolno** wycinać, kopiować, skalować ani rzutować pikseli z plików w `assets/concepts/`, także twarzy z atlasów.
- **Metoda:** proceduralnie albo przez wypiekanie w Blenderze, czyli szum, wzory, rzeźba wysokości, z której powstaje normalna, okluzja i krzywizna, oraz warstwy brudu. Rozdzielczość ma wystarczyć do oglądania z bliska.
- **Dotyczy też istniejących bibliotek** zrobionych z kafli konceptów: skóry, tkanin i twarzy wrogów, a w świecie także biblioteki budynków.

## Ograniczenia, o których trzeba pamiętać

- Modele powstają generatorami w Blenderze (Python). Taki sposób ma swój pułap jakości: nie zastąpi ręcznej rzeźby artysty. Agent ma wyciągnąć z niego jak najwięcej i uczciwie opisać, czego nie da się osiągnąć.
- Oryginały użytkownika (`assets/concepts/*`, `Untitled.glb`, `~/*.blend`) są tylko do odczytu.
