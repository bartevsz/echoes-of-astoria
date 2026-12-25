// Wspólne dla poziomów roślinności (scripts/world/veg_lod.gd): odległość każdej instancji od kamery gracza
// (także w przebiegu cieni). Siatka środkowa i impostor wymieniają się na jednym progu (far_begin); bez
// przenikania wzorem pikseli, które zostawiało ciemne kropki na tle mgły.
uniform vec3 center;
uniform float near_end;
uniform float far_begin;
uniform float margin;
