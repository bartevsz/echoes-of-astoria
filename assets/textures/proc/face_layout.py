"""Wspólne punkty twarzy [m, układ postaci: x w lewo postaci = w prawo patrzącego, z w górę].
Korzystają z nich rzeźba głowy (assets/blender/human_base.py) i malowanie twarzy (build_face_textures),
żeby oczodoły, nos i usta z siatki pokrywały się z rysunkiem. Czysty Python (bez numpy i bpy)."""

FACE_BOX = (-0.13, 0.13, 1.57, 1.83)  # prostokąt tekstury twarzy: x0, x1, z0, z1
EYE_X, EYE_Z = 0.033, 1.700
BROW_Z = 1.716
NOSE_TIP_Z = 1.660
NOSTRIL_Z = 1.652
MOUTH_Z = 1.628
CHIN_Z = 1.598
HEAD_Z0, HEAD_Z1 = 1.578, 1.826
