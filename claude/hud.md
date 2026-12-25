# HUD: informacje na ekranie

Źródło: plik użytkownika `hud.md.pdf` z 23.12.2026. Ten dokument zastępuje wersję roboczą i rozszerza zadanie Z5.4 (`podzial-agentow.md`). Decyzje do otwartych pytań podjął użytkownik 23.12 (sekcja 6).

## 1. Układ stały

- **Paski gracza:** pasek życia i pasek kondycji (staminy) jeden pod drugim, w środkowej dolnej części ekranu.
- **Przedziałki** na obu paskach, żeby było widać, kiedy robi się gorąco.
- **Poziom bohatera** w środkowej górnej części ekranu.
- **Pasek życia wroga** nad jego głową, gdy wróg jest w stanie walki.

## 2. Informacje przy celowniku lub trafianym hitboxie

Pojawiają się na środku ekranu, wokół celownika albo miejsca trafienia, czyli jak najbliżej hitboxa:

- zadane obrażenia (dokładna wartość);
- combo w formie „x<liczba>”, np. „x1”, „x4”;
- trafienia krytyczne słownie, np. „Critical hit!”, w kolorze czerwonym;
- obrażenia od lodu na niebiesko, od ognia na pomarańczowo; działają tak samo jak krytyki.

## 3. Tło przy obrażeniach

- **Efekt:** przy obrażeniach na tle ekranu pojawia się plama krwi albo chmura lub szum, w kolorze czerwonym.
- **Siła:** najmocniejsze uderzenie daje największą nieprzezroczystość.
- **Szum:** w odcieniach szarości. Czerń się nie pokazuje, biel i szarości mają odpowiednią przezroczystość i są pokolorowane na czerwono.

## 4. Zasady wyświetlania

- **Rozmieszczenie:** napisy pojawiają się w różnych miejscach, żeby następny nie przykrył poprzedniego.
- **Animacja napisów:** ucieczka w górę, zmniejszanie się, zanikanie (fade-out).
- **Pole akcji:** informacje o ciężkich atakach, bloku, parry i innych akcjach pokazywanych animacją trafiają do mniej istotnego pola, w prawym górnym rogu, mniejszą czcionką. Tam zanikają, a nowe wpadają od góry, jak ściana rosnąca w dół.

## 5. Wpływ na zadania

- **Z5.4:** rozszerzone z „pasek HP i wskaźnik combo” na: pasek HP, pasek kondycji, poziom bohatera, liczby obrażeń, combo, komunikaty krytyków i żywiołów, tło przy obrażeniach i pasek HP wroga nad głową.
- **Kontrakty:** HUD tylko odbiera sygnały (`hp_changed`, `stamina_changed`, `damage_taken`, `damage_avoided`, `weapon_hit_landed`, `weapon_charge_changed`, `block_resolved`, `parry_succeeded` itd.). Nie liczy obrażeń ani combo. Jeśli brakuje danych (np. pozycji trafienia, krytyka, żywiołu albo numeru combo), sygnał trzeba rozszerzyć po stronie walki, a nie liczyć to w HUD.

## 6. Decyzje (23.12)

1. **Combo** resetuje się przy innym wrogu albo po czasie bez trafienia. Czas startowy to 3 s, do strojenia (wartość startowa ustalona przez koordynatora, bo użytkownik nie podał liczby).
2. **Słabszy cios przy combo** (chybienie) też pokazuje liczbę obrażeń.
3. **PERFECT BLOK** pokazuje komunikat w polu akcji z kosztem staminy. Parry i kontra usunięte (decyzja użytkownika 24.12). „Critical hit!” zostaje tylko dla krytyków.
4. **Pasek kondycji** jest widoczny zawsze.
5. **Czytelność przy krawędziach (gamepad, FPP):** napisy trzymają się bezpiecznego obszaru, ok. 10% od krawędzi. To wartość startowa, do sprawdzenia przy obsłudze pada.
6. **Plama krwi / szum:** nieprzezroczystość rośnie z obrażeniem względem maksymalnego HP, zgodnie z sekcją 3 (najmocniejsze uderzenie = największa nieprzezroczystość).
