/**
 * @file FausseMidiShare.c
 *
 * Fausse MidiShare pour le programme d'essai : cellules et événements alloués
 * par calloc, avec un compteur pour repérer les fuites. Seules les fonctions
 * de MidiShareStub.h existent.
 *
 * Une cellule fait ici 64 octets (16 dans MidiShare sur i386), pour loger les
 * structures de CLCE.h avec des pointeurs de 8 octets, et pour que les lectures
 * hors champ du binaire (le faux événement de tête de SCut) tombent dans une
 * mémoire allouée et mise à zéro plutôt qu'au hasard.
 */

#include <stdlib.h>
#include <string.h>
#include "../MidiShareStub.h"

#define TAILLE_CELLULE 64

/* Nombre de cellules allouées et pas encore libérées. */
long fausseMidiShareCellules = 0;

MidiEvPtr MidiNewCell(void)
{
    MidiEvPtr c = (MidiEvPtr)calloc(1, TAILLE_CELLULE);
    if (c) fausseMidiShareCellules++;
    return c;
}

void MidiFreeCell(MidiEvPtr c)
{
    if (c) {
        free(c);
        fausseMidiShareCellules--;
    }
}

MidiEvPtr MidiNewEv(short typeNum)
{
    MidiEvPtr e = MidiNewCell();
    if (e) e->evType = (Byte)typeNum;
    return e;
}

/* Comme MidiShare : copie tous les champs, link remis à nul. */
MidiEvPtr MidiCopyEv(MidiEvPtr e)
{
    MidiEvPtr c;
    if (!e) return 0;
    c = MidiNewCell();
    if (c) {
        memcpy(c, e, sizeof(TMidiEv));
        c->link = 0;
    }
    return c;
}

void MidiFreeEv(MidiEvPtr e)
{
    MidiFreeCell(e);
}

MidiSeqPtr MidiNewSeq(void)
{
    return (MidiSeqPtr)MidiNewCell();
}

/* Ajout en fin de séquence (pour l'essai, sans tri par date). */
void MidiAddSeq(MidiSeqPtr s, MidiEvPtr e)
{
    if (!s || !e) return;
    e->link = 0;
    if (s->last) s->last->link = e;
    else         s->first = e;
    s->last = e;
}

void MidiClearSeq(MidiSeqPtr s)
{
    MidiEvPtr e, n;
    if (!s) return;
    for (e = s->first; e; e = n) {
        n = e->link;
        MidiFreeEv(e);
    }
    s->first = s->last = 0;
}

void MidiFreeSeq(MidiSeqPtr s)
{
    MidiClearSeq(s);
    MidiFreeCell((MidiEvPtr)s);
}
