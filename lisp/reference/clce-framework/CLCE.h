/**
 * @file CLCE.h
 *
 * Interface reconstruite de CLCE.framework (binaire du 17 octobre 2011,
 * `CLCE.framework/Versions/A/CLCE`, tranches ppc_7400 et i386), dont le source
 * C est perdu. Les structures sont déduites des décalages lus dans le
 * désassemblage i386 ; les noms des structures et de leurs champs sont choisis
 * ici, seuls les noms de fonctions exportées sont d'origine.
 *
 * Deux structures, chacune logée dans une cellule MidiShare de 16 octets
 * (MidiNewCell) :
 *
 *  - la partition (`ScoreRec`), un curseur en « fermeture éclair » : les
 *    événements avant le curseur forment une liste chaînée à rebours (du plus
 *    proche du curseur au premier de la partition), ceux après le curseur une
 *    liste chaînée dans l'ordre ;
 *  - la piste (`TrackRec`), avec deux événements sentinelles (début et fin) et
 *    une marque (`TrkMarkRec`), elle aussi en fermeture éclair.
 *
 * Les fonctions de rappel : `SelectProc` rend un Boolean (le binaire ne lit
 * que l'octet bas %al du résultat) ; `TransformProc` ne rend rien.
 */

#ifndef CLCE_H
#define CLCE_H

#include "MidiShareStub.h"

/* ------------------------------------------------------------------------ */
/* Partition                                                                */
/* ------------------------------------------------------------------------ */

/*
 * Partition (une cellule MidiShare) :
 *   +0   pos   nombre d'événements avant le curseur (SPrevPos ; SNextPos = pos+1)
 *   +4   date  date courante
 *   +8   prev  événement juste avant le curseur ; sa liste `link` remonte vers
 *              le début de la partition (liste inversée)
 *   +0xc next  événement juste après le curseur ; sa liste `link` va vers la fin
 */
typedef struct ScoreRec {
    CLong     pos;
    CULong    date;
    MidiEvPtr prev;
    MidiEvPtr next;
} ScoreRec, *ScorePtr;

typedef Boolean (*SelectProc)(MidiEvPtr e);
typedef void    (*TransformProc)(MidiEvPtr e);

ScorePtr  SNew(void);
void      SFree(ScorePtr s);
void      SClearAll(ScorePtr s);

CLong     SCurDate(ScorePtr s);
CLong     SPrevPos(ScorePtr s);
CLong     SNextPos(ScorePtr s);
MidiEvPtr SPrevEv(ScorePtr s);
MidiEvPtr SNextEv(ScorePtr s);

CLong     SSize(ScorePtr s, SelectProc sel, CLong dur, CLong len);
CLong     SDuration(ScorePtr s, SelectProc sel, CLong dur, CLong len, CLong full);

CLong     SGoBeginDate(ScorePtr s, CLong date);
CLong     SGoEndDate(ScorePtr s, CLong date);
CLong     SGoBeforePos(ScorePtr s, SelectProc sel, CLong pos);
CLong     SGoAfterPos(ScorePtr s, CLong pos);
CLong     SMoveAtDate(ScorePtr s, SelectProc sel, CLong len);

MidiEvPtr SForwardRead(ScorePtr s);
MidiEvPtr SBackwardRead(ScorePtr s);
CLong     SForwardWrite(ScorePtr s, MidiEvPtr e);
CLong     SBackwardWrite(ScorePtr s, MidiEvPtr e);
MidiEvPtr SRemoveEv(ScorePtr s);

CLong     SCopy(ScorePtr s, ScorePtr dst, SelectProc sel, CLong dur, CLong len);
CLong     SCut(ScorePtr s, ScorePtr dst, SelectProc sel, CLong dur, CLong len);
CLong     SSplice(ScorePtr s, ScorePtr dst, CLong dur, CLong len);
CLong     SMix(ScorePtr s, ScorePtr src, SelectProc sel, TransformProc trs, CLong dur, CLong len);
CLong     SInsert(ScorePtr s, ScorePtr src, SelectProc sel, TransformProc trs, CLong dur, CLong len);

/* Attention : la transformation vient AVANT la sélection (voir README). */
CLong     STransform(ScorePtr s, TransformProc trs, SelectProc sel, CLong dur, CLong len);
void      SSort(ScorePtr s);
/* Rend le nombre de notes formées ; l'interface Lisp la déclare :void. */
CLong     SMatchKeyOff(ScorePtr s);

/* ------------------------------------------------------------------------ */
/* Piste                                                                    */
/* ------------------------------------------------------------------------ */

/*
 * Marque d'une piste (une cellule MidiShare) :
 *   +0   next  premier événement après la marque ; la liste finit par la
 *              sentinelle de fin
 *   +4   prev  dernier événement avant la marque ; la liste (inversée) finit par
 *              la sentinelle de début
 *   +8   pos   nombre d'événements avant la marque, sentinelle de début exclue
 *   +0xc len   nombre d'événements de la piste, sentinelles exclues
 */
typedef struct TrkMarkRec {
    MidiEvPtr next;
    MidiEvPtr prev;
    CLong     pos;
    CLong     len;
} TrkMarkRec, *TrkMarkPtr;

/*
 * Piste (une cellule MidiShare) :
 *   +0   begin     sentinelle de début (typeSeqNum, date 0, link toujours nul)
 *   +4   end       sentinelle de fin (typeEndTrack) ; sa date est la durée de
 *                  la piste (TrkSize) ; son link est toujours nul
 *   +8   mark      la marque
 *   +0xc reserved  mis à 0 par TrkCopy, jamais lu
 */
typedef struct TrackRec {
    MidiEvPtr  begin;
    MidiEvPtr  end;
    TrkMarkPtr mark;
    CLong      reserved;
} TrackRec, *TrackPtr;

TrackPtr   TrkNew(void);
void       TrkFree(TrackPtr t);
TrackPtr   TrkClear(TrackPtr t);
TrackPtr   TrkCopy(TrackPtr t);
CLong      TrkLen(TrackPtr t);
CULong     TrkSize(TrackPtr t);
CULong     TrkResize(TrackPtr t, CULong size);
CLong      TrkFind(TrackPtr t, CULong date);
TrackPtr   TrkAddDate(TrackPtr t, CLong date, MidiEvPtr e);
TrackPtr   TrkAdd(TrackPtr t, CLong pos, MidiEvPtr e);
MidiEvPtr  TrkRem(TrackPtr t, CLong pos);
MidiEvPtr  TrkGet(TrackPtr t, CLong pos);
TrackPtr   Seq2Trk(MidiSeqPtr seq);
MidiSeqPtr Trk2Seq(TrackPtr t);

#endif /* CLCE_H */
