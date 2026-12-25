# Repozytorium na GitHubie

Prywatne: https://github.com/bartevsz/echoes-of-astoria

- `robocze` (główna): projekt do edycji. Stan prac do przejęcia na innym urządzeniu: `claude/przekazanie/START.md`.
- `gra`: gotowa gra na Windows, 1920x1080, pełny ekran. Każda wersja to ok. 1,1 GB limitu GitHuba, więc tylko ważniejsze wydania.

## Nowe urządzenie, jeden raz

1. Zainstaluj Git, Git LFS, GitHub CLI i Godota 4.8 (wersja standardowa).
2. `gh auth login --web`
3. `git lfs install`
4. `gh repo clone bartevsz/echoes-of-astoria`
5. Otwórz folder w Godocie. Pierwsze otwarcie trwa dłużej, bo Godot importuje pliki.

Samą grę pobierzesz tak: `gh repo clone bartevsz/echoes-of-astoria gra -- --single-branch -b gra`

## Codzienna praca

- Przed pracą: `git pull`
- Po pracy: `git add -A`, `git commit -m "co się zmieniło"`, `git push`

Nie edytuj mapy na dwóch urządzeniach naraz: Git nie połączy sam dwóch wersji `world_map.tscn` ani terenu.

## Nowa wersja gry

Eksport „Windows Desktop” z czystej kopii gałęzi `robocze` (`~/echoes-eksport`), potem pliki do `~/echoes-gra` i zapis na gałęzi `gra`.
