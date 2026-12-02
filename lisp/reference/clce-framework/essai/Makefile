# Programme d'essai du C reconstruit de CLCE.framework.
#   make -C essai          compile (sans avertissement exigé) et lance l'essai
#   make -C essai objets   compile seulement Score.c et Track.c, comme demandé
# Les fichiers produits vont dans $(SORTIE), hors du dépôt par défaut.

SORTIE ?= $(or $(TMPDIR),/tmp)/clce-framework-essai
CC      = clang
CFLAGS  = -std=c99 -Wall -Wextra -Werror

SOURCES = ../Score.c ../Track.c FausseMidiShare.c essai.c

.PHONY: essai objets
essai: $(SORTIE)/essai
	$(SORTIE)/essai

$(SORTIE)/essai: $(SOURCES) ../CLCE.h ../MidiShareStub.h
	mkdir -p $(SORTIE)
	$(CC) $(CFLAGS) -o $@ $(SOURCES)

objets:
	mkdir -p $(SORTIE)
	$(CC) -std=c99 -Wall -Wextra -c ../Score.c -o $(SORTIE)/Score.o
	$(CC) -std=c99 -Wall -Wextra -c ../Track.c -o $(SORTIE)/Track.o
