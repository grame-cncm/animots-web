/**
 * @file essai.c
 *
 * Programme d'essai du C reconstruit de CLCE.framework, avec une fausse
 * MidiShare (FausseMidiShare.c). Chaque vérification compare le résultat du C
 * à la valeur attendue d'après la lecture du désassemblage i386.
 *
 * Portée : cet essai prouve la cohérence du C reconstruit avec l'analyse du
 * binaire, pas son identité au binaire, qu'aucun macOS actuel ne peut plus
 * exécuter (PowerPC et i386 32 bits seulement). Il tourne sur une machine
 * petit-boutiste (arm64 ou x86_64), comme i386 : SSort y montre donc le
 * comportement de la tranche i386.
 *
 * Notation : une partition s'écrit « date/id … | … (pos=… date=…) », la barre
 * marquant le curseur ; l'id d'un événement est rangé dans son champ refNum,
 * que CLCE ne lit jamais.
 *
 * Construction et lancement : voir le README (make -C essai).
 */

#include <stdio.h>
#include <string.h>
#include "../CLCE.h"

extern long fausseMidiShareCellules;

static int nbOk = 0, nbEchecs = 0;

static void verifie(const char *quoi, long obtenu, long attendu)
{
    if (obtenu == attendu) {
        nbOk++;
        printf("ok      %s = %ld\n", quoi, obtenu);
    } else {
        nbEchecs++;
        printf("ÉCHEC   %s = %ld (attendu %ld)\n", quoi, obtenu, attendu);
    }
}

static void verifieTexte(const char *quoi, const char *obtenu, const char *attendu)
{
    if (strcmp(obtenu, attendu) == 0) {
        nbOk++;
        printf("ok      %s : %s\n", quoi, obtenu);
    } else {
        nbEchecs++;
        printf("ÉCHEC   %s : %s\n        attendu : %s\n", quoi, obtenu, attendu);
    }
}

/* ---------------------------------------------------------------------- */
/* Outils                                                                 */
/* ---------------------------------------------------------------------- */

static MidiEvPtr ev(Byte type, int id, Byte pitch, Byte vel)
{
    MidiEvPtr e = MidiNewEv(type);
    e->refNum = (Byte)id;
    e->info.note.pitch = pitch;
    e->info.note.vel = vel;
    return e;
}

/* Écriture « à la midi-send » : SGoEndDate puis SForwardWrite. */
static void ecrit(ScorePtr s, CLong date, MidiEvPtr e)
{
    SGoEndDate(s, date);
    SForwardWrite(s, e);
}

/* Partition « date/id … | … (pos=… date=…) », sans bouger le curseur. */
static const char *texte(ScorePtr s)
{
    static char buf[2048];
    MidiEvPtr avant[256], e;
    int n = 0, i;
    size_t l;

    for (e = s->prev; e && n < 256; e = Link(e)) avant[n++] = e;
    buf[0] = 0;
    for (i = n - 1; i >= 0; i--) {
        l = strlen(buf);
        snprintf(buf + l, sizeof buf - l, "%lu/%d ", (unsigned long)Date(avant[i]), RefNum(avant[i]));
    }
    l = strlen(buf);
    snprintf(buf + l, sizeof buf - l, "|");
    for (e = s->next; e; e = Link(e)) {
        l = strlen(buf);
        snprintf(buf + l, sizeof buf - l, " %lu/%d", (unsigned long)Date(e), RefNum(e));
    }
    l = strlen(buf);
    snprintf(buf + l, sizeof buf - l, " (pos=%ld date=%lu)", (long)s->pos, (unsigned long)s->date);
    return buf;
}

/* Liste « date/id/type[/dur] » d'une partition, du début à la fin. */
static const char *notes(ScorePtr s)
{
    static char buf[2048];
    MidiEvPtr tous[256], avant[256], e;
    int n = 0, m = 0, i;
    size_t l;

    for (e = s->prev; e && n < 256; e = Link(e)) avant[n++] = e;
    for (i = n - 1; i >= 0; i--) tous[m++] = avant[i];
    for (e = s->next; e && m < 256; e = Link(e)) tous[m++] = e;
    buf[0] = 0;
    for (i = 0; i < m; i++) {
        e = tous[i];
        l = strlen(buf);
        if (EvType(e) == typeNote)
            snprintf(buf + l, sizeof buf - l, "%lu/%d/note%u ", (unsigned long)Date(e), RefNum(e), (unsigned)(unsigned short)Dur(e));
        else
            snprintf(buf + l, sizeof buf - l, "%lu/%d/t%d ", (unsigned long)Date(e), RefNum(e), EvType(e));
    }
    l = strlen(buf);
    if (l) buf[l - 1] = 0;
    return buf;
}

/* Sélection : id pair. Journal des arguments reçus. */
static ScorePtr partitionSurveillee = 0;
static char journal[256];

static Boolean selPair(MidiEvPtr e)
{
    size_t l = strlen(journal);
    if (partitionSurveillee && e == (MidiEvPtr)&partitionSurveillee->next) {
        snprintf(journal + l, sizeof journal - l, "tête ");
        return 0;
    }
    snprintf(journal + l, sizeof journal - l, "%d ", RefNum(e));
    return (RefNum(e) % 2) == 0;
}

static Boolean selId1(MidiEvPtr e)
{
    return RefNum(e) == 1;
}

static void trsVel(MidiEvPtr e)
{
    e->info.note.vel = 99;
}

static void trsPlus256(MidiEvPtr e)
{
    Date(e) += 256;
}

/* ---------------------------------------------------------------------- */
/* Essais des fonctions S…                                                */
/* ---------------------------------------------------------------------- */

static void essaiVide(void)
{
    ScorePtr s = SNew();
    printf("\n== partition vide\n");
    verifie("SPrevPos", SPrevPos(s), 0);
    verifie("SNextPos", SNextPos(s), 1);
    verifie("SCurDate", SCurDate(s), 0);
    verifie("SPrevEv nul", SPrevEv(s) == 0, 1);
    verifie("SNextEv nul", SNextEv(s) == 0, 1);
    verifie("SSize", SSize(s, 0, 1000, 1000), 0);
    verifie("SSize(partition nulle)", SSize(0, 0, 1000, 1000), 0);
    verifie("SGoBeforePos(…, 5) rend SNextPos", SGoBeforePos(s, 0, 5), 1);
    SFree(s);
}

static void essaiOrdreInsertion(void)
{
    ScorePtr s = SNew();
    printf("\n== ordre d'insertion à date égale\n");
    ecrit(s, 2, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 3, 60, 100));
    ecrit(s, 5, ev(typeKeyOn, 4, 60, 100));
    verifieTexte("SGoEndDate + SForwardWrite (midi-send)", texte(s),
                 "2/1 5/4 | 10/2 10/3 (pos=2 date=5)");
    SClearAll(s);
    verifieTexte("SClearAll", texte(s), "| (pos=0 date=0)");

    SGoBeginDate(s, 10); SForwardWrite(s, ev(typeKeyOn, 1, 60, 100));
    SGoBeginDate(s, 10); SForwardWrite(s, ev(typeKeyOn, 2, 60, 100));
    SGoBeginDate(s, 10); verifie("SForwardWrite rend SNextPos", SForwardWrite(s, ev(typeKeyOn, 3, 60, 100)), 2);
    verifieTexte("SGoBeginDate + SForwardWrite (seq2score)", texte(s),
                 "10/3 | 10/2 10/1 (pos=1 date=10)");
    verifie("SBackwardWrite rend SNextPos", SBackwardWrite(s, ev(typeKeyOn, 4, 60, 100)), 2);
    verifieTexte("SBackwardWrite", texte(s), "10/3 | 10/4 10/2 10/1 (pos=1 date=10)");
    SFree(s);
}

static ScorePtr partition4(void)
{
    ScorePtr s = SNew();
    ecrit(s, 2, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 3, 60, 100));
    ecrit(s, 5, ev(typeKeyOn, 4, 60, 100));
    return s;                               /* 2/1 5/4 10/2 10/3 */
}

static void essaiLecture(void)
{
    ScorePtr s = partition4();
    MidiEvPtr e;
    printf("\n== lecture et retrait\n");
    verifie("SGoBeginDate(0) rend 0", SGoBeginDate(s, 0), 0);
    verifieTexte("au début", texte(s), "| 2/1 5/4 10/2 10/3 (pos=0 date=0)");
    e = SForwardRead(s); verifie("SForwardRead rend id", RefNum(e), 1);
    verifieTexte("date = celle du nouveau suivant", texte(s), "2/1 | 5/4 10/2 10/3 (pos=1 date=5)");
    e = SForwardRead(s); verifie("SForwardRead rend id", RefNum(e), 4);
    e = SBackwardRead(s); verifie("SBackwardRead rend id", RefNum(e), 4);
    verifieTexte("date = celle du nouveau PRÉCÉDENT", texte(s), "2/1 | 5/4 10/2 10/3 (pos=1 date=2)");
    SForwardRead(s); SForwardRead(s); SForwardRead(s);
    verifieTexte("au bout, date inchangée", texte(s), "2/1 5/4 10/2 10/3 | (pos=4 date=10)");
    verifie("SForwardRead au bout nul", SForwardRead(s) == 0, 1);
    SGoBeginDate(s, 5);
    e = SRemoveEv(s);
    verifie("SRemoveEv rend id", RefNum(e), 4);
    verifie("SRemoveEv : link non remis à nul", Link(e) == SNextEv(s), 1);
    verifieTexte("après SRemoveEv", texte(s), "2/1 | 10/2 10/3 (pos=1 date=10)");
    MidiFreeEv(e);
    SFree(s);
}

static void essaiPositions(void)
{
    ScorePtr s = partition4();
    printf("\n== positions\n");
    verifie("SGoBeforePos(nul, 3)", SGoBeforePos(s, 0, 3), 3);
    verifieTexte("  état", texte(s), "2/1 5/4 | 10/2 10/3 (pos=2 date=10)");
    verifie("SGoBeforePos(nul, 99)", SGoBeforePos(s, 0, 99), 5);
    verifieTexte("  état", texte(s), "2/1 5/4 10/2 10/3 | (pos=4 date=10)");
    verifie("SGoBeforePos(nul, -5)", SGoBeforePos(s, 0, -5), 1);
    verifieTexte("  état", texte(s), "| 2/1 5/4 10/2 10/3 (pos=0 date=2)");
    verifie("SGoBeforePos(nul, 2)", SGoBeforePos(s, 0, 2), 2);
    verifieTexte("  date du suivant", texte(s), "2/1 | 5/4 10/2 10/3 (pos=1 date=5)");
    verifie("SGoAfterPos(1)", SGoAfterPos(s, 1), 2);
    verifieTexte("  date du précédent", texte(s), "2/1 | 5/4 10/2 10/3 (pos=1 date=2)");
    verifie("SGoAfterPos(0)", SGoAfterPos(s, 0), 1);
    verifieTexte("  date du suivant faute de précédent", texte(s), "| 2/1 5/4 10/2 10/3 (pos=0 date=2)");

    /* Avec sélection (id pair : 4 et 2) */
    journal[0] = 0;
    verifie("SGoBeforePos(pair, 1)", SGoBeforePos(s, selPair, 1), 1);
    verifieTexte("  appels de sel", journal, "1 ");
    SGoAfterPos(s, 3);
    verifie("SGoBeforePos(pair, 2) : avant le 1er sélectionné", SGoBeforePos(s, selPair, 2), 2);
    verifieTexte("  état", texte(s), "2/1 | 5/4 10/2 10/3 (pos=1 date=5)");
    verifie("SGoBeforePos(pair, 3) : avant le 2e sélectionné", SGoBeforePos(s, selPair, 3), 3);
    verifieTexte("  état", texte(s), "2/1 5/4 | 10/2 10/3 (pos=2 date=10)");
    verifie("SGoBeforePos(pair, 10)", SGoBeforePos(s, selPair, 10), 5);
    SFree(s);
}

static void essaiMoveAtDate(void)
{
    ScorePtr s = SNew();
    int i;
    printf("\n== SMoveAtDate\n");
    for (i = 1; i <= 4; i++) ecrit(s, 10, ev(typeKeyOn, i, 60, 100));
    SGoBeginDate(s, 10);
    verifie("SMoveAtDate(nul, 2)", SMoveAtDate(s, 0, 2), 3);
    SGoBeginDate(s, 10);
    verifie("SMoveAtDate(pair, 5) : avant le 1er sélectionné", SMoveAtDate(s, selPair, 5), 2);
    SGoBeginDate(s, 10);
    verifie("SMoveAtDate(pair, 1)", SMoveAtDate(s, selPair, 1), 2);
    SGoBeginDate(s, 10);
    verifie("SMoveAtDate(nul, 0)", SMoveAtDate(s, 0, 0), 1);
    SGoBeginDate(s, 5);
    verifie("SMoveAtDate à une date sans événement", SMoveAtDate(s, 0, 9), 1);
    verifie("  date inchangée", SCurDate(s), 5);
    SFree(s);
}

static ScorePtr partitionNotes(void)
{
    ScorePtr s = SNew();
    MidiEvPtr e;
    e = ev(typeNote, 1, 60, 100); Dur(e) = 100; ecrit(s, 0, e);
    ecrit(s, 50, ev(typeKeyOn, 2, 60, 100));
    e = ev(typeNote, 3, 60, 100); Dur(e) = 5; ecrit(s, 80, e);
    ecrit(s, 200, ev(typeKeyOn, 4, 60, 100));
    SGoBeginDate(s, 0);
    return s;                               /* 0/1(100) 50/2 80/3(5) 200/4 */
}

static void essaiTailleDuree(void)
{
    ScorePtr s = partitionNotes();
    printf("\n== SSize, SDuration\n");
    verifie("SSize(nul, 1000, 1000)", SSize(s, 0, 1000, 1000), 4);
    verifie("SSize(nul, 200, …) : borne stricte", SSize(s, 0, 200, 1000), 3);
    verifie("SSize(nul, 1000, 2)", SSize(s, 0, 1000, 2), 2);
    verifie("SSize(pair, 1000, 1)", SSize(s, selPair, 1000, 1), 1);
    verifie("SSize(nul, 0, 5)", SSize(s, 0, 0, 5), 0);
    verifie("SDuration(nul, 1000, 1000, 0)", SDuration(s, 0, 1000, 1000, 0), 200);
    verifie("SDuration(nul, 200, 1000, 0)", SDuration(s, 0, 200, 1000, 0), 80);
    verifie("SDuration(nul, 200, 1000, 1)", SDuration(s, 0, 200, 1000, 1), 100);
    SGoBeginDate(s, 50);
    verifie("SDuration(nul, 1000, 1000, 1) depuis 50", SDuration(s, 0, 1000, 1000, 1), 150);
    verifie("  le curseur n'a pas bougé", SNextPos(s), 2);
    SFree(s);
}

static void essaiCopieCoupe(void)
{
    ScorePtr s = partitionNotes(), d = SNew();
    int i;
    printf("\n== SCopy, SCut, SSplice\n");
    SGoBeginDate(s, 50);
    verifie("SCopy(nul, 100, 1000)", SCopy(s, d, 0, 100, 1000), 2);
    verifieTexte("  destination", texte(d), "| 0/2 30/3 (pos=0 date=0)");
    verifieTexte("  source inchangée", texte(s), "0/1 | 50/2 80/3 200/4 (pos=1 date=50)");
    SFree(s);

    s = SNew();
    for (i = 1; i <= 4; i++) ecrit(s, 10 * (i - 1), ev(typeKeyOn, i, 60, 100));
    SGoBeginDate(s, 0);
    partitionSurveillee = s;
    journal[0] = 0;
    verifie("SCut(pair, 1000, 1000)", SCut(s, d, selPair, 1000, 1000), 2);
    verifieTexte("  sel reçoit le PRÉCÉDENT", journal, "tête 1 2 2 ");
    verifieTexte("  source", texte(s), "| 0/1 10/2 (pos=0 date=0)");
    verifieTexte("  destination", texte(d), "| 20/3 30/4 (pos=0 date=0)");
    partitionSurveillee = 0;
    SFree(s);

    s = SNew();
    for (i = 1; i <= 4; i++) ecrit(s, 10 * (i - 1), ev(typeKeyOn, i, 60, 100));
    SGoBeginDate(s, 10);
    verifie("SSplice(15, grand)", SSplice(s, d, 15, 1000000), 2);
    verifieTexte("  source refermée de 15", texte(s), "0/1 | 15/4 (pos=1 date=10)");
    verifieTexte("  destination", texte(d), "| 0/2 10/3 (pos=0 date=0)");
    SFree(s);

    s = SNew();
    for (i = 1; i <= 4; i++) ecrit(s, 10 * (i - 1), ev(typeKeyOn, i, 60, 100));
    SGoBeginDate(s, 10);
    verifie("SSplice(300000000, 1)", SSplice(s, d, 300000000, 1), 1);
    verifieTexte("  premier restant ramené à la date courante", texte(s), "0/1 | 10/3 20/4 (pos=1 date=10)");
    SFree(s);
    SFree(d);
}

static ScorePtr partitionSource(void)
{
    ScorePtr src = SNew();
    ecrit(src, 0, ev(typeKeyOn, 5, 60, 100));
    ecrit(src, 0, ev(typeKeyOn, 6, 60, 100));
    ecrit(src, 10, ev(typeKeyOn, 7, 60, 100));
    ecrit(src, 50, ev(typeKeyOn, 8, 60, 100));
    return src;                             /* 0/5 0/6 10/7 50/8, curseur au bout */
}

static void essaiMelange(void)
{
    ScorePtr s = SNew(), src = partitionSource();
    printf("\n== SMix, SInsert\n");
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 20, ev(typeKeyOn, 3, 60, 100));
    SGoBeginDate(s, 10);
    verifie("SMix(nul, nul, 20, 100)", SMix(s, src, 0, 0, 20, 100), 3);
    verifieTexte("  après les événements de même date", texte(s),
                 "0/1 | 10/2 10/5 10/6 20/3 20/7 (pos=1 date=10)");
    verifieTexte("  source ramenée au début", texte(src), "| 0/5 0/6 10/7 50/8 (pos=0 date=0)");
    SFree(s);

    s = SNew();
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 20, ev(typeKeyOn, 3, 60, 100));
    SGoBeginDate(s, 10);
    verifie("SInsert(nul, nul, 20, 100)", SInsert(s, src, 0, 0, 20, 100), 3);
    verifieTexte("  la suite reculée de 20", texte(s),
                 "0/1 | 10/5 10/6 20/7 30/2 40/3 (pos=1 date=10)");
    verifie("SInsert(source nulle) : décale quand même", SInsert(s, 0, 0, 0, 5, 100), 0);
    verifieTexte("  état", texte(s), "0/1 | 15/5 15/6 25/7 35/2 45/3 (pos=1 date=10)");
    SFree(s);
    SFree(src);
}

static void essaiTransformTri(void)
{
    ScorePtr s = SNew();
    int i;
    printf("\n== STransform, SSort\n");
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 20, ev(typeKeyOn, 3, 60, 100));
    SGoBeginDate(s, 0);
    verifie("STransform(trs, nul, …) : trs en 2e argument", STransform(s, trsVel, 0, 1000, 1000), 3);
    verifie("  vélocité changée", Vel(SNextEv(s)), 99);
    verifie("STransform(trs nul) rend 0", STransform(s, 0, selId1, 1000, 1000), 0);
    verifie("STransform(+256 sur id 1)", STransform(s, trsPlus256, selId1, 1000, 1000), 1);
    verifieTexte("  SSort i386 : 256 passe avant 10 et 20", texte(s),
                 "| 256/1 10/2 20/3 (pos=0 date=0)");
    SFree(s);

    s = SNew();
    ecrit(s, 1, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 2, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 256, ev(typeKeyOn, 3, 60, 100));
    ecrit(s, 513, ev(typeKeyOn, 4, 60, 100));
    SSort(s);
    verifieTexte("SSort de 1, 2, 256, 513 (clé = date aux octets inversés)", texte(s),
                 "256/3 1/1 | 513/4 2/2 (pos=2 date=513)");
    SFree(s);

    s = SNew();
    for (i = 1; i <= 4; i++) ecrit(s, 7, ev(typeKeyOn, i, 60, 100));
    SGoBeginDate(s, 7);
    SForwardRead(s); SForwardRead(s);
    SSort(s);
    verifieTexte("SSort à dates égales : après le curseur, puis avant à l'envers", texte(s),
                 "| 7/3 7/4 7/2 7/1 (pos=0 date=7)");
    SFree(s);
}

static void essaiKeyOff(void)
{
    ScorePtr s = SNew();
    MidiEvPtr e;
    printf("\n== SMatchKeyOff\n");
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 62, 100));
    ecrit(s, 100, ev(typeKeyOff, 3, 60, 0));
    ecrit(s, 150, ev(typeKeyOn, 4, 62, 0));      /* KeyOn vélocité 0 */
    ecrit(s, 200, ev(typeKeyOff, 5, 64, 0));     /* sans KeyOn */
    ecrit(s, 300, ev(typeKeyOn, 6, 60, 100));    /* jamais fermé */
    SGoBeginDate(s, 150);
    verifie("SMatchKeyOff rend le nombre de notes", SMatchKeyOff(s), 2);
    verifieTexte("  événements", notes(s), "0/1/note100 10/2/note140 200/5/t2 300/6/t1");
    verifieTexte("  curseur au bout, date 0", texte(s), "0/1 10/2 200/5 300/6 | (pos=4 date=0)");
    SFree(s);

    s = SNew();
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 70000, ev(typeKeyOff, 2, 60, 0));
    SMatchKeyOff(s);
    verifieTexte("durée tronquée sur 16 bits (70000 - 65536)", notes(s), "0/1/note4464");
    SFree(s);

    s = SNew();
    ecrit(s, 0, ev(typeKeyOn, 1, 60, 100));
    ecrit(s, 10, ev(typeKeyOn, 2, 60, 100));
    ecrit(s, 20, ev(typeKeyOff, 3, 60, 0));
    ecrit(s, 30, ev(typeKeyOn, 4, 60, 100));
    ecrit(s, 40, ev(typeKeyOff, 5, 60, 0));
    ecrit(s, 50, ev(typeKeyOff, 6, 60, 0));
    SMatchKeyOff(s);
    verifieTexte("appariement non FIFO (case libérée reprise)", notes(s),
                 "0/1/note20 10/2/note40 30/4/note10");
    SFree(s);

    s = SNew();
    e = ev(typeKeyOn, 1, 60, 100); e->chan = 1; ecrit(s, 0, e);
    e = ev(typeKeyOff, 2, 60, 0); e->chan = 2; ecrit(s, 10, e);
    e = ev(typeKeyOn, 3, 61, 100); e->port = 1; ecrit(s, 20, e);
    e = ev(typeKeyOff, 4, 61, 0); e->port = 0; ecrit(s, 30, e);
    verifie("canal ou port différents : pas de note", SMatchKeyOff(s), 0);
    SFree(s);
}

/* ---------------------------------------------------------------------- */
/* Essais des pistes                                                      */
/* ---------------------------------------------------------------------- */

static const char *piste(TrackPtr t)
{
    static char buf[1024];
    MidiEvPtr avant[256], e;
    int n = 0, i;
    size_t l;

    for (e = t->mark->prev; e && n < 256; e = Link(e)) avant[n++] = e;
    buf[0] = 0;
    for (i = n - 1; i >= 0; i--) {
        l = strlen(buf);
        snprintf(buf + l, sizeof buf - l, "%lu/%d ", (unsigned long)Date(avant[i]), (avant[i] == t->begin) ? -1 : RefNum(avant[i]));
    }
    l = strlen(buf);
    snprintf(buf + l, sizeof buf - l, "|");
    for (e = t->mark->next; e; e = Link(e)) {
        l = strlen(buf);
        snprintf(buf + l, sizeof buf - l, " %lu/%d", (unsigned long)Date(e), (e == t->end) ? -2 : RefNum(e));
    }
    l = strlen(buf);
    snprintf(buf + l, sizeof buf - l, " (pos=%ld len=%ld)", (long)t->mark->pos, (long)t->mark->len);
    return buf;
}

static void essaiPistes(void)
{
    TrackPtr t, c;
    MidiSeqPtr seq;
    MidiEvPtr e;
    int n;

    printf("\n== pistes (sentinelles : début -1, fin -2)\n");
    t = TrkNew();
    verifieTexte("TrkNew", piste(t), "0/-1 | 0/-2 (pos=0 len=0)");
    TrkAddDate(t, 10, ev(typeKeyOn, 1, 60, 100));
    TrkAddDate(t, 5, ev(typeKeyOn, 2, 60, 100));
    TrkAddDate(t, 10, ev(typeKeyOn, 3, 60, 100));
    verifieTexte("TrkAddDate 10, 5, 10", piste(t), "0/-1 5/2 10/1 10/3 | 10/-2 (pos=3 len=3)");
    TrkAddDate(t, -3, ev(typeKeyOn, 4, 60, 100));
    verifieTexte("TrkAddDate -3 : marque avant l'événement", piste(t), "0/-1 | 0/4 5/2 10/1 10/3 10/-2 (pos=0 len=4)");
    verifie("TrkLen", TrkLen(t), 4);
    verifie("TrkSize", (long)TrkSize(t), 10);
    verifie("TrkGet(2) rend id", RefNum(TrkGet(t, 2)), 1);
    verifie("TrkFind(6)", TrkFind(t, 6), 2);
    e = ev(typeKeyOn, 5, 60, 100);
    Date(e) = 100;
    TrkAdd(t, 1, e);
    verifieTexte("TrkAdd(1, date 100) : date ramenée à 5", piste(t), "0/-1 0/4 | 5/5 5/2 10/1 10/3 10/-2 (pos=1 len=5)");
    e = ev(typeKeyOn, 6, 60, 100);
    Date(e) = 50;
    TrkAdd(t, 99, e);
    verifieTexte("TrkAdd(99, date 50) : durée allongée", piste(t), "0/-1 0/4 5/5 5/2 10/1 10/3 | 50/6 50/-2 (pos=5 len=6)");
    verifie("TrkResize(20) refusé", (long)TrkResize(t, 20), 50);
    verifie("TrkResize(70)", (long)TrkResize(t, 70), 70);
    e = TrkRem(t, 0);
    verifie("TrkRem(0) rend id", RefNum(e), 4);
    MidiFreeEv(e);
    verifie("TrkGet(10) hors bornes", TrkGet(t, 10) == 0, 1);
    verifie("TrkGet(len) marque au bout : sentinelle de fin", TrkGet(t, 5) == t->end, 1);

    c = TrkCopy(t);
    verifieTexte("TrkCopy", piste(c), "0/-1 5/5 5/2 10/1 10/3 50/6 | 70/-2 (pos=5 len=5)");
    TrkFree(c);

    seq = Trk2Seq(t);
    for (n = 0, e = First(seq); e; e = Link(e)) n++;
    verifie("Trk2Seq : événements + fin de piste", n, 6);
    verifie("  dernier : typeEndTrack", EvType(Last(seq)), typeEndTrack);
    verifie("  daté de la durée", (long)Date(Last(seq)), 70);
    verifie("  marque ramenée à 0", t->mark->pos, 0);
    TrkFree(t);

    Date(First(seq)) = 0;
    e = ev(typeEndTrack, 9, 0, 0);
    Date(e) = 40;
    MidiAddSeq(seq, e);
    {
        /* séquence : 0/5 5/2 10/1 10/3 50/6 70/fin 40/fin(9) — la copie
           s'arrête au premier typeEndTrack */
        TrackPtr u = Seq2Trk(seq);
        verifieTexte("Seq2Trk : jusqu'au premier typeEndTrack", piste(u), "0/-1 0/5 5/2 10/1 10/3 50/6 | 70/-2 (pos=5 len=5)");
        TrkClear(u);
        verifieTexte("TrkClear", piste(u), "0/-1 | 0/-2 (pos=0 len=0)");
        verifie("TrkResize(0) d'une piste vide", (long)TrkResize(u, 0), 0);
        TrkResize(u, 30);
        verifie("TrkResize(0) après 30 : refusé", (long)TrkResize(u, 0), 30);
        TrkFree(u);
    }
    MidiFreeSeq(seq);
}

int main(void)
{
    printf("Essai du C reconstruit de CLCE.framework (fausse MidiShare)\n");
    essaiVide();
    essaiOrdreInsertion();
    essaiLecture();
    essaiPositions();
    essaiMoveAtDate();
    essaiTailleDuree();
    essaiCopieCoupe();
    essaiMelange();
    essaiTransformTri();
    essaiKeyOff();
    essaiPistes();
    printf("\n== bilan\n");
    verifie("cellules non libérées", fausseMidiShareCellules, 0);
    printf("\n%d vérifications, %d échec(s)\n", nbOk + nbEchecs, nbEchecs);
    return nbEchecs ? 1 : 0;
}
