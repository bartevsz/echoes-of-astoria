"""Plan zamku rozbudowanego z fort.blend użytkownika: jedno źródło wymiarów dla generate_castle.py, wnętrz i testów.

Układ (Blender): X wschód (brama), Y północ, Z góra, metry; Godot = (x, z, -y). Dziedziniec z = 0, piętra co 4 m:
-4 loch, 0 parter, 4 galeria, 8 korona muru i komnaty, 12 strych, wyżej wieże.
Obrys muru, brama i trzy ośmioboczne wieże pochodzą z fort.blend (skala F), blok w narożniku stał się domem głównym.
Uruchomienie: python3 assets/blender/castle_plan.py  ->  data/world/castle_plan.json
"""
import json
import math
import os

F = 1.5                       # skala obrysu użytkownika
STOREY = 4.0
WALK = 8.0                    # korona muru
WALL_T = 2.6                  # grubość muru obwodowego

# Zewnętrzny obrys muru z przekroju fort.blend (z = 1,5), od południowej strony bramy zgodnie z zegarem.
FORT_OUTER = [(21.46, -5.36), (21.8, -8.26), (21.29, -11.23), (20.43, -13.82), (16.99, -13.73), (13.19, -13.75), (9.34, -15.04),
              (5.36, -16.51), (0.96, -17.05), (-3.27, -17.0), (-7.06, -16.56), (-10.94, -15.42), (-14.93, -13.82), (-18.61, -12.06),
              (-19.74, -8.17), (-20.82, -3.97), (-22.69, 1.55), (-21.54, 4.62), (-20.19, 6.72), (-19.03, 9.25), (-18.07, 11.72),
              (-14.75, 11.88), (-11.02, 11.98), (-7.34, 13.53), (-3.65, 15.09), (0.04, 15.25), (4.92, 13.45), (9.17, 11.55),
              (13.21, 9.94), (17.07, 9.65), (20.47, 9.21), (21.14, 5.6), (21.38, 1.8), (21.41, -0.47)]
OUTER = [(x * F, y * F) for x, y in FORT_OUTER]

GATE = dict(x0=27.0, x1=34.5, y0=-10.2, y1=1.4, t=0.9, pass_y0=-6.4, pass_y1=-2.4, pass_h=5.0, roof=12.0,
            turrets=[(34.2, -9.6), (34.2, 0.8)], turret_a=2.0, turret_top=15.0)
PALAS = dict(x0=-17.0, x1=6.0, y0=-19.5, y1=-5.5, t=1.2, eaves=13.4, ridge=20.4)
DONJON = dict(x0=-27.0, x1=-17.0, y0=-9.5, y1=0.5, t=1.4, top=28.0)
ANNEX = dict(x0=-25.0, x1=-17.0, y0=-17.5, y1=-9.5, t=1.0, top=8.0)
BARRACKS = dict(x0=-13.0, x1=-4.0, y0=11.0, y1=16.4, t=0.4, eaves=3.4, ridge=6.9)
SMITHY = dict(x0=-2.6, x1=3.6, y0=15.2, y1=19.6, eaves=2.7, high=4.1)
STABLE = dict(p0=(8.2, -21.6), p1=(18.2, -18.1), depth=4.2, eaves=2.6, high=4.2)
CISTERN = dict(c=(9.5, 2.5), a=4.4, z=-4.0, well_r=0.85)
# Galeria wielkiej sali (z = 4): pas zachodni do west_x1 i pas północny od north_y0, balustrada od strony sali, słupy pod krawędzią.
GALLERY = dict(west_x1=-7.1, north_y0=-9.1, z=4.0, thick=0.35, posts_n=[-3.6, 0.0, 3.2], posts_w=[-14.5, -10.5])
PORCH = dict(x0=6.0, x1=9.6, y0=-16.2, y1=-6.4, z=4.0)
BALCONIES = [dict(id="balkon_pana", x0=6.0, x1=7.9, y0=-16.2, y1=-12.2, z=8.0), dict(id="balkon_korytarza", x0=-4.4, x1=0.4, y0=-5.5, y1=-3.8, z=8.0)]

# Wieże użytkownika. a = apotema zewnętrzna, t = grubość muru, s2 = kąt startu biegu z piętra z = 8, turn = +1/-1 kierunek.
TOWERS = {
    "SE": dict(c=(24.3, -13.95), a=4.9, t=1.0, base=0, top=20, s2=163.0, turn=1, roof="blanki"),
    "NE": dict(c=(24.2, 7.8), a=4.9, t=1.0, base=-4, top=24, s2=197.0, turn=-1, roof="blanki"),
    "NW": dict(c=(-22.2, 10.3), a=4.9, t=1.0, base=0, top=24, s2=287.0, turn=-1, roof="helm"),
}
STAIR_ARC, STAIR_STEP, STAIR_HOLE, STAIR_R = 140.0, 160.0, 83.0, 2.5

# Schody w domu głównym: pas przejściowy od północy (na poziomie piętra), trzy biegi wokół szybu.
MAIN_STAIR = dict(x0=-15.8, x1=-10.3, y0=-12.2, y1=-6.7, strip=1.6, w=1.4, levels=[-4, 0, 4, 8])
DONJON_STAIR = dict(x0=-25.6, x1=-18.4, y0=-8.1, y1=-0.9, w=1.3, start_x=-19.4, end_y=-6.2, levels=[0, 4, 8, 12, 16, 20, 24])
ANNEX_STAIR = dict(x0=-24.0, x1=-17.0, y0=-16.5, y1=-9.5, w=1.3, start_x=-18.2, end_y=-14.4, levels=[-4, 0])
SECRET_STAIR = dict(x0=-3.0, x1=-1.8, y0=-16.6, y1=-10.6, z=8.0)
GATE_STAIR = dict(x0=27.9, x1=29.0, y0=-8.6, y1=-2.4, z=8.0)
WALL_STAIR = dict(p0=(18.6, 12.6), p1=(6.2, 17.4), w=1.7, z=0.0)

# Otwory: id, środek (x, y), spód z, szerokość, wysokość, rodzaj skrzydła, sekret.
# skrzydło: "" przejście, drzwi, dwuskrzydlowe, krata, brona, regal, sciana (tajne przesuwne), okucie = drzwi okute
DOORS = [
    # dom główny
    ("sala_wejscie", 5.4, -12.5, 0, 2.6, 3.7, "dwuskrzydlowe", 0), ("sala_klatka", -9.9, -7.5, 0, 1.3, 2.4, "drzwi", 0),
    ("sala_kuchnia", -9.9, -15.5, 0, 1.2, 2.3, "drzwi", 0), ("kuchnia_zaulek", -11.8, -18.9, 0, 1.1, 2.2, "okucie", 0),
    ("klatka_dziedziniec", -13.0, -6.1, 0, 1.4, 2.5, "okucie", 0), ("klatka_donzon_0", -17.1, -7.4, 0, 1.2, 2.3, "okucie", 0),
    ("klatka_galeria", -9.9, -7.5, 4, 1.3, 2.4, "drzwi", 0), ("galeria_biblioteka", -9.9, -15.5, 4, 1.2, 2.3, "drzwi", 0),
    ("galeria_ganek", 5.4, -7.7, 4, 1.2, 2.3, "drzwi", 0), ("klatka_donzon_4", -17.1, -7.4, 4, 1.2, 2.3, "drzwi", 0),
    ("klatka_korytarz", -9.9, -7.5, 8, 1.3, 2.4, "drzwi", 0), ("klatka_donzon_8", -17.1, -7.4, 8, 1.2, 2.3, "drzwi", 0),
    ("korytarz_balkon", -2.0, -6.1, 8, 1.4, 2.5, "drzwi", 0), ("korytarz_rada", -6.5, -9.8, 8, 1.3, 2.4, "drzwi", 0),
    ("korytarz_pan", 1.8, -9.8, 8, 1.3, 2.4, "drzwi", 0), ("rada_kaplica", -9.9, -15.5, 8, 1.4, 2.5, "drzwi", 0),
    ("pan_balkon", 5.4, -14.2, 8, 1.3, 2.4, "drzwi", 0), ("kaplica_taras", -16.4, -15.5, 8, 1.1, 2.2, "okucie", 0),
    ("strych", -9.9, -7.9, 12, 1.2, 2.2, "drzwi", 0),
    # sekrety domu głównego: skrytka w bibliotece, za beczkami w kuchni, z lochu do skarbca, szafa pana, ściana celi
    ("sekret_biblioteka", -16.4, -15.5, 4, 1.5, 2.4, "regal", 1), ("sekret_kuchnia", -16.4, -15.5, 0, 1.3, 2.2, "sciana", 1),
    ("sekret_skarbiec", -16.4, -15.5, -4, 1.3, 2.2, "sciana", 1), ("sekret_szafa", -1.55, -17.4, 8, 1.2, 2.2, "regal", 1),
    ("sekret_cela", 5.4, -8.9, -4, 1.3, 2.0, "sciana", 1),
    # loch
    ("loch_straz", -9.9, -7.5, -4, 1.3, 2.3, "okucie", 0), ("loch_klucznik", -9.9, -15.5, -4, 1.2, 2.2, "okucie", 0),
    ("loch_korytarz", -5.8, -12.5, -4, 1.6, 2.4, "krata", 0),
    *[("cela_%d" % (i + 1), x, y, -4, 1.0, 2.2, "krata", 0) for i, (x, y) in enumerate(
        [(-3.95, -13.8), (-0.35, -13.8), (3.2, -13.8), (-3.95, -11.2), (-0.35, -11.2), (3.2, -11.2)])],
    # donżon
    ("donzon_mur", -26.3, -7.2, 8, 1.1, 2.2, "okucie", 0), ("donzon_hurdycja", -20.6, -8.8, 24, 1.1, 2.1, "drzwi", 0),
    # brama
    ("brama_wjazd", 33.9, -4.4, 0, 4.0, 5.0, "brona", 0), ("brama_dziedziniec", 27.5, -4.4, 0, 4.0, 5.0, "", 0),
    ("brama_wartownia", 29.4, -6.85, 0, 1.0, 2.2, "okucie", 0), ("brama_odzwierny", 29.4, -1.95, 0, 1.0, 2.2, "drzwi", 0),
    ("brama_mur_n", 31.0, 0.95, 8, 1.1, 2.2, "okucie", 0), ("brama_mur_s", 31.2, -9.75, 8, 1.1, 2.2, "okucie", 0),
    # koszary
    ("koszary", -8.0, 11.2, 0, 1.3, 2.2, "drzwi", 0),
]
# Drzwi wież: (wieża, z, kierunek w stopniach, szerokość, wysokość, skrzydło, sekret)
TOWER_DOORS = [("SE", 0, 135, 1.2, 2.3, "okucie", 0), ("SE", 8, 0, 1.1, 2.2, "drzwi", 0), ("NE", 0, 270, 1.2, 2.3, "okucie", 0),
               ("NE", 8, 0, 1.1, 2.2, "drzwi", 0), ("NE", -4, 180, 1.2, 2.1, "sciana", 1), ("NW", 0, 315, 1.2, 2.3, "okucie", 0),
               ("NW", 8, 90, 1.1, 2.2, "drzwi", 0), ("NW", 16, 135, 1.1, 2.2, "drzwi", 0)]

# Okna: środek (x, y), parapet z, szerokość, wysokość, rodzaj: luk (gotyckie z szybą), szczelina, witraz, krata
WINDOWS = [
    # wielka sala: północ (nad galerią i pod nią), południe wysoko
    *[(x, -6.1, 5.1, 1.2, 2.3, "luk") for x in (-7.4, -3.4, 0.6, 3.6)], *[(x, -6.1, 1.2, 1.0, 2.0, "luk") for x in (-6.0, -2.0, 2.0)],
    *[(x, -18.9, 4.2, 1.3, 3.1, "luk") for x in (-7.2, -4.6, 0.8, 3.4)], (5.4, -10.0, 5.0, 1.2, 2.4, "luk"), (5.4, -15.0, 5.0, 1.2, 2.4, "luk"),
    # kuchnia, biblioteka, kaplica, klatka
    (-13.8, -18.9, 1.6, 0.8, 1.2, "krata"), (-13.0, -18.9, 5.0, 1.2, 2.0, "luk"),
    (-14.4, -18.9, 9.0, 1.2, 3.0, "witraz"), (-11.7, -18.9, 9.0, 1.2, 3.0, "witraz"),
    (-13.0, -6.1, 5.0, 1.1, 2.2, "luk"), (-13.0, -6.1, 9.0, 1.1, 2.2, "luk"),
    # korytarz i komnaty
    (-7.4, -6.1, 9.0, 1.1, 2.1, "luk"), (-4.8, -6.1, 9.0, 1.1, 2.1, "luk"), (3.0, -6.1, 9.0, 1.1, 2.1, "luk"),
    (-8.0, -18.9, 9.0, 1.2, 2.2, "luk"), (-5.2, -18.9, 9.0, 1.2, 2.2, "luk"), (0.4, -18.9, 9.0, 1.2, 2.2, "luk"), (3.0, -18.9, 9.0, 1.2, 2.2, "luk"),
    (5.4, -11.6, 9.0, 1.1, 2.1, "luk"), (5.4, -12.5, 14.4, 1.6, 2.6, "luk"),
    # donżon: zachód, wschód ponad domem, południe ponad przybudówką
    *[(-26.3, -4.6, z + 1.2, 0.35, 1.5, "szczelina") for z in (0, 4)], *[(-20.6, 0.0, z + 1.1, 0.35, 1.5, "szczelina") for z in (0, 4)],
    *[(-20.6, -8.8, z + 1.0, 1.0, 2.0, "luk") for z in (12, 16, 20)], *[(-17.7, -4.6, z + 1.0, 1.0, 2.0, "luk") for z in (4, 8, 12, 16, 20, 24)],
    # brama
    (33.95, -7.8, 9.1, 0.35, 1.5, "szczelina"), (33.95, -1.0, 9.1, 0.35, 1.5, "szczelina"), (27.45, -7.7, 9.0, 0.9, 1.6, "luk"),
    (27.45, -2.2, 9.0, 0.9, 1.6, "luk"),
    # koszary
    (-10.8, 11.2, 1.1, 0.9, 1.1, "krata"), (-5.4, 11.2, 1.1, 0.9, 1.1, "krata"),
]
# Tylko kierunki, przy których okna nie przecina bieg schodów (test_castle_scene sprawdza to samo).
TOWER_WINDOWS = [(k, z, a) for k, z, dirs in [
    ("SE", 4, (0, 180, 270)), ("SE", 12, (90, 180, 270)), ("SE", 16, (0, 90, 270)),
    ("NE", 4, (0, 90, 180)), ("NE", 12, (45, 90, 225)), ("NE", 16, (0, 45, 270)), ("NE", 20, (90, 180, 270)),
    ("NW", 4, (90, 180, 270)), ("NW", 12, (135, 180, 315)), ("NW", 16, (45, 90, 180)), ("NW", 20, (45, 180, 270, 315))] for a in dirs]

# Pokoje: id, nazwa, przeznaczenie, spód z, wysokość w świetle, kształt [x0, y0, x1, y1] albo wieża/oktagon, nastrój światła
ROOMS = [
    ("wielka_sala", "Wielka sala", "uczty i sądy; tron na podwyższeniu przy zachodniej ścianie, kominek na południu, galeria od zachodu i północy", 0, 7.5, [-9.5, -18.3, 4.8, -6.7], "ciepłe, uroczyste"),
    ("kuchnia", "Kuchnia", "palenisko, stół, beczki zasłaniające tajne przejście w zachodniej ścianie (y = -15,5)", 0, 3.5, [-15.8, -18.3, -10.3, -13.0], "ogień z paleniska"),
    ("klatka", "Klatka schodowa", "łączy loch, parter, galerię, komnaty i strych; w szybie wisi żyrandol", 0, 3.5, [-15.8, -12.2, -10.3, -6.7], "kinkiety"),
    ("galeria", "Galeria wielkiej sali", "pas zachodni i północny nad salą, wyjście na taras ganku", 4, 3.5, [-9.5, -18.3, 4.8, -6.7], "odblask sali"),
    ("biblioteka", "Biblioteka", "regały, pulpit; jeden regał (zachód, y = -15,5) jest tajnymi drzwiami", 4, 3.5, [-15.8, -18.3, -10.3, -13.0], "świece"),
    ("korytarz", "Korytarz komnat", "chodnik, gobeliny, balkon na dziedziniec", 8, 3.5, [-9.5, -9.5, 4.8, -6.7], "kinkiety, okna"),
    ("rada", "Komnata rady", "stół z mapą, krzesła, tarcze; przejście do kaplicy", 8, 3.5, [-9.5, -18.3, -3.5, -10.1], "świecznik"),
    ("komnata_pana", "Komnata pana zamku", "łoże, kominek, szafa zasłaniająca tajne schody (zachód, y = -17,4), balkon", 8, 3.5, [-1.3, -18.3, 4.8, -10.1], "ciepłe, przytulne"),
    ("kaplica", "Kaplica", "ołtarz pod witrażami na południu, klęczniki, wyjście na taras", 8, 3.5, [-15.8, -18.3, -10.3, -13.0], "świece i witraże"),
    ("strych", "Strych", "skład pod dachem", 12, 6.0, [-9.5, -18.3, -4.0, -6.7], "jedna latarnia, półmrok"),
    ("ukryta_komnata", "Zaginiona komnata", "SEKRET: dostępna tylko tajnymi schodami z komnaty pana; rzeczy kogoś, kto się tu ukrywał", 12, 6.0, [-3.6, -18.3, 4.8, -6.7], "świece, kurz"),
    ("straznica_lochu", "Izba strażników lochu", "stół, broń, dyby, wejście do bloku cel", -4, 3.5, [-9.5, -18.3, -6.0, -6.7], "jedna pochodnia"),
    ("korytarz_cel", "Korytarz cel", "między kratami sześciu cel", -4, 3.5, [-5.6, -13.7, 4.8, -11.3], "słabe pochodnie, reszta w mroku"),
    *[("cela_%d" % (i + 1), "Cela %d" % (i + 1), t, -4, 3.5, r, "mrok") for i, (r, t) in enumerate([
        ([-5.6, -18.3, -2.3, -13.9], "prycza, wiadro"), ([-2.0, -18.3, 1.3, -13.9], "szkielet, kajdany"), ([1.6, -18.3, 4.8, -13.9], "wisząca klatka"),
        ([-5.6, -11.1, -2.3, -6.7], "słoma, wiadro"), ([-2.0, -11.1, 1.3, -6.7], "prycza, znaki na ścianie"),
        ([1.6, -11.1, 4.8, -6.7], "SEKRET: wschodnia ściana (y = -8,9) odsuwa się do tunelu")])],
    ("klucznik", "Izba klucznika", "stół z kluczami, prycza, kufer; zachodnia ściana kryje przejście do skarbca", -4, 3.5, [-15.8, -18.3, -10.3, -13.0], "świeca"),
    ("skarbiec", "Skarbiec", "SEKRET: złoto, zbroje, skrzynie; schody w górę do przybudówki", -4, 3.5, [-24.0, -16.5, -17.0, -9.5], "zimny półmrok, błysk złota"),
    ("relikwiarz", "Zapomniany magazyn", "SEKRET: poziom między skarbcem a studium, drugie przejście do kuchni", 0, 3.5, [-24.0, -16.5, -17.0, -9.5], "jedna świeca"),
    ("tajne_studium", "Tajne studium", "SEKRET: za regałem biblioteki; biurko, zakazane księgi, schody w dół", 4, 3.5, [-24.0, -16.5, -17.0, -9.5], "świece"),
    ("cysterna", "Stara cysterna", "SEKRET: pod studnią dziedzińca; woda, filary, światło ze studni; łączy loch z wieżą północno-wschodnią", -4, 3.5, dict(oktagon=[9.5, 2.5], apotema=4.4), "snop światła z góry"),
    ("donzon_0", "Zbrojownia", "stojaki z bronią, zbroje", 0, 3.5, [-25.6, -8.1, -18.4, -0.9], "pochodnie"),
    ("donzon_4", "Izba straży", "stół, ławy, prycze", 4, 3.5, [-25.6, -8.1, -18.4, -0.9], "pochodnia, okno"),
    ("donzon_8", "Kancelaria kasztelana", "biurko, regały, wyjście na mur", 8, 3.5, [-25.6, -8.1, -18.4, -0.9], "świece, okno"),
    ("donzon_12", "Sala map", "stół z mapą", 12, 3.5, [-25.6, -8.1, -18.4, -0.9], "świecznik"),
    ("donzon_16", "Archiwum", "regały, skrzynie z dokumentami", 16, 3.5, [-25.6, -8.1, -18.4, -0.9], "świece"),
    ("donzon_20", "Pracownia alchemika", "stół alchemiczny, półki, sfera armilarna", 20, 3.5, [-25.6, -8.1, -18.4, -0.9], "zielonkawe i ciepłe"),
    ("donzon_24", "Izba wartownika", "strzały, prycza, wyjście na drewnianą hurdycję od południa", 24, 3.5, [-25.6, -8.1, -18.4, -0.9], "latarnia"),
    ("donzon_szczyt", "Szczyt donżonu", "taras z blankami, chorągiew; wyjście ze schodów w wieżyczce północno-zachodniej", 28, 0, [-25.6, -8.1, -18.4, -0.9], "niebo"),
    *[("wieza_%s_%d" % (k, z), n, t, z, 3.7, dict(wieza=k), m) for k, z, n, t, m in [
        ("SE", 0, "Wieża południowo-wschodnia, skład", "beczki, worki", "latarnia"), ("SE", 4, "Izba łuczników", "strzały, tarcza", "pochodnia"),
        ("SE", 8, "Wartownia muru", "ława, broń, wyjście na mur", "pochodnia"), ("SE", 12, "Sypialnia straży", "prycze", "świeca"), ("SE", 16, "Izba balisty", "zapas bełtów", "latarnia"),
        ("NE", -4, "Piwnica wieży", "SEKRET: koniec tunelu z cysterny", "mrok"), ("NE", 0, "Wieża północno-wschodnia, wejście", "skrzynie, tarcze; schody w dół do piwnicy", "pochodnia"),
        ("NE", 4, "Skład żywności", "worki, beczki", "latarnia"), ("NE", 8, "Wartownia muru", "ława, broń, wyjście na mur", "pochodnia"), ("NE", 12, "Izba gościnna", "łóżko, stół", "świece"),
        ("NE", 16, "Izba dowódcy", "stół, mapa, zbroja", "świece"), ("NE", 20, "Czatownia", "strzały, stołek", "latarnia"),
        ("NW", 0, "Wieża uczonego, wejście", "drwa, skrzynie", "pochodnia"), ("NW", 4, "Zielnik", "suszone zioła, półki", "świece"), ("NW", 8, "Wartownia muru", "ława, wyjście na mur", "pochodnia"),
        ("NW", 12, "Komnata uczonego", "łóżko, biurko", "świece"), ("NW", 16, "Pracownia gwiazd", "sfera armilarna, mapy, balkon", "świece"), ("NW", 20, "Skład instrumentów", "kufry, zwoje", "latarnia")]],
    ("wieza_SE_szczyt", "Szczyt wieży południowo-wschodniej", "balista", 20, 0, dict(wieza="SE"), "niebo"),
    ("wieza_NE_szczyt", "Szczyt wieży północno-wschodniej", "chorągiew, kosz ogniowy", 24, 0, dict(wieza="NE"), "niebo, ogień"),
    ("wieza_NW_szczyt", "Obserwatorium", "luneta pod otwartym hełmem", 24, 4, dict(wieza="NW"), "niebo, świeca"),
    ("wartownia", "Wartownia bramy", "stojak z bronią, ława", 0, 3.5, [27.9, -9.3, 33.6, -7.3], "pochodnia"),
    ("odzwierny", "Izba odźwiernego", "prycza, stolik, klucze", 0, 3.5, [27.9, -1.5, 33.6, 0.5], "świeca"),
    ("mechanizm", "Izba mechanizmu bramy", "kołowrót brony (środek 31.6, -4.4), otwory obronne; schody na taras", 8, 3.5, [27.9, -9.3, 33.6, 0.5], "pochodnie"),
    ("taras_bramy", "Taras bramy", "blanki, dwie wieżyczki, balista", 12, 0, [27.9, -9.3, 33.6, 0.5], "niebo"),
    ("koszary", "Koszary", "prycze piętrowe, stół, piec", 0, 3.0, [-12.6, 11.4, -4.4, 16.0], "palenisko"),
    ("kuznia", "Kuźnia", "palenisko, kowadło, narzędzia; otwarta od południa", 0, 2.7, [-2.6, 15.2, 3.6, 19.6], "żar"),
    ("stajnia", "Stajnia", "boksy, siano, żłoby przy murze południowym, obrócona wzdłuż muru; otwarta od północy", 0, 2.6, dict(pas=[[8.2, -21.6], [18.2, -18.1]], glebokosc=4.2), "latarnia"),
    ("dziedziniec", "Dziedziniec", "studnia (9.5, 2.5), plac ćwiczeń przy koszarach, wozy, posąg na osi bramy", 0, 0, [-16.0, -5.0, 27.0, 14.0], "pochodnie przy wejściach, kosze ogniowe"),
    ("ogrod", "Ogród zielny", "grządki, ławka, ule między donżonem a wieżą uczonego", 0, 0, [-28.0, 1.0, -17.0, 5.0], "latarnia"),
    ("zaulek", "Zaułek kuchenny", "drwa, beczki, śmieci za domem głównym", 0, 0, [-12.0, -22.0, 6.0, -19.6], "jedna latarnia"),
    ("taras_kaplicy", "Taras kaplicy", "dach przybudówki: rośliny w wazonach, ławka, wyjście na mur", 8, 0, [-24.0, -17.0, -17.0, -9.6], "niebo"),
    ("taras_ganku", "Taras ganku", "nad arkadami wejścia do wielkiej sali", 4, 0, [6.0, -16.2, 9.6, -6.4], "niebo"),
]

# Trasy, które muszą pozostać wolne (wnętrza): prostokąty schodów i biegów w rzucie, z zakresem pięter.
KEEP_CLEAR = [
    dict(co="klatka schodowa (całe pomieszczenie; tylko ściany i szyb)", rect=[-15.8, -12.2, -10.3, -6.7], z=[-4, 14]),
    dict(co="schody donżonu, pas północny", rect=[-25.6, -2.4, -18.4, -0.9], z=[0, 30]), dict(co="schody donżonu, pas zachodni", rect=[-25.6, -6.4, -24.1, -0.9], z=[0, 30]),
    dict(co="schody przybudówki, pas północny", rect=[-24.0, -11.0, -17.4, -9.5], z=[-4, 7]), dict(co="schody przybudówki, pas zachodni", rect=[-24.0, -14.6, -22.5, -9.5], z=[-4, 7]),
    dict(co="tajne schody", rect=[-3.0, -18.3, -1.8, -10.0], z=[8, 14]), dict(co="schody bramy", rect=[27.9, -9.3, 29.2, -1.2], z=[8, 14]),
    dict(co="schody na mur z dziedzińca", poly=[[19.6, 11.0], [20.2, 13.8], [5.0, 19.0], [4.2, 16.6]], z=[0, 9]),
    dict(co="korytarz cel", rect=[-5.6, -13.7, 4.8, -11.3], z=[-4, -1]), dict(co="przejazd bramy", rect=[26.0, -6.4, 36.0, -2.4], z=[0, 5]),
]


def tower_stair(t, level):
    """Kąt startu i końca biegu z piętra `level` (stopnie, znak = kierunek)."""
    k = (level - 8) / STOREY
    s = t["s2"] + t["turn"] * STAIR_STEP * k
    return s % 360.0, t["turn"] * STAIR_ARC


def clear_sector(t, level):
    """Wolny wycinek piętra wieży: [od, do] w stopniach przeciwnie do zegara (bez biegu w górę i otworu z dołu)."""
    s, arc = tower_stair(t, level)
    has_up = level < t["top"]
    has_hole = level > t["base"]
    p, _ = tower_stair(t, level - 4)
    end = p + arc
    if t["turn"] > 0:
        a = s + arc if has_up else end
        b = end - STAIR_HOLE if has_hole else s
    else:
        a = end + STAIR_HOLE if has_hole else s
        b = s + arc if has_up else end
    return [round(a % 360.0, 1), round(b % 360.0, 1)]


def godot(x, y, z):
    return [round(x, 3), round(z, 3), round(-y, 3)]


def export():
    rooms = []
    for rid, name, use, z, h, shape, mood in ROOMS:
        r = dict(id=rid, nazwa=name, uklad=use, z=z, wysokosc=h, swiatlo=mood)
        if isinstance(shape, list):
            r["prostokat"] = shape
        else:
            r.update(shape)
            if "wieza" in shape:
                t = TOWERS[shape["wieza"]]
                r.update(srodek=t["c"], apotema=round(t["a"] - t["t"], 2), promien_wolny=STAIR_R, wolny_wycinek_przy_scianie=clear_sector(t, z))
        rooms.append(r)
    doors = [dict(id=d[0], x=d[1], y=d[2], z=d[3], szer=d[4], wys=d[5], skrzydlo=d[6], sekret=bool(d[7])) for d in DOORS]
    for k, z, a, w, h, leaf, s in TOWER_DOORS:
        t = TOWERS[k]
        r = t["a"] - t["t"] / 2
        doors.append(dict(id="wieza_%s_%d" % (k, z), x=round(t["c"][0] + r * math.cos(math.radians(a)), 3), y=round(t["c"][1] + r * math.sin(math.radians(a)), 3),
                          z=z, szer=w, wys=h, skrzydlo=leaf, sekret=bool(s), kierunek=a))
    windows = [dict(x=w[0], y=w[1], z=w[2], szer=w[3], wys=w[4], rodzaj=w[5]) for w in WINDOWS]
    windows += [dict(wieza=k, pietro=z, kierunek=a) for k, z, a in TOWER_WINDOWS]
    out = dict(opis="Plan zamku (assets/blender/castle_plan.py). Współrzędne Blendera w metrach: x wschód, y północ, z góra; Godot = (x, z, -y).",
               pietro=STOREY, obrys_muru=[[round(v, 2) for v in p] for p in OUTER], grubosc_muru=WALL_T, korona_muru=WALK, galeria=GALLERY, ganek=PORCH, pokoje=rooms, drzwi=doors,
               okna=windows, trzymaj_wolne=KEEP_CLEAR)
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "world", "castle_plan.json")
    json.dump(out, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("plan: %d pomieszczeń, %d drzwi (%d tajnych), %d okien" % (len(rooms), len(doors), sum(d["sekret"] for d in doors), len(windows)))


if __name__ == "__main__":
    export()
