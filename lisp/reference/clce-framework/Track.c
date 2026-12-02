/**
 * @file Track.c
 *
 * Fonctions de piste `Trk…`, `Seq2Trk` et `Trk2Seq` de CLCE.framework,
 * réécrites en C à partir du binaire i386 du 17 octobre 2011. C'est une
 * structure à part : aucune fonction du binaire ne les appelle (ni les S…, ni
 * la lecture et l'écriture des fichiers, qui passent par des séquences
 * MidiShare). Elles sont déclarées côté Lisp dans
 * `Tools/3-Music/3-XTD-CLCE/2-Tracks/1-Tracks-Interface.lisp`.
 *
 * Une piste a deux événements sentinelles : `begin` (typeSeqNum, date 0) au
 * fond de la liste avant la marque, et `end` (typeEndTrack) au bout de la
 * liste après la marque ; la date de `end` est la durée de la piste. Les
 * positions comptent les événements hors sentinelles : de 0 (marque juste
 * après `begin`) à len (marque juste avant `end`).
 *
 * Chaque fonction porte l'adresse de son début dans la tranche i386.
 */

#include "CLCE.h"

/* Pas élémentaires de la marque, sans mise à jour de pos (écrits en ligne). */
static void MarkForward(TrkMarkPtr m)
{
    MidiEvPtr e = m->next;
    m->next = Link(e);
    Link(e) = m->prev;
    m->prev = e;
}

static void MarkBackward(TrkMarkPtr m)
{
    MidiEvPtr e = m->prev;
    m->prev = Link(e);
    Link(e) = m->next;
    m->next = e;
}

/*
 * 0x3ceb — fonction interne, jamais appelée dans le binaire : le compilateur
 * l'a recopiée en ligne dans TrkAdd, TrkRem, TrkGet, TrkResize et Trk2Seq.
 *
 * Amène la marque à la position pos. Une position négative compte depuis la
 * fin (pos + len). Hors de [0, len[, la position est bornée (à len, ou à 0)
 * et la fonction rend 0 ; sinon elle rend 1.
 *
 * SIC : si la position bornée est égale à la position actuelle (par exemple
 * pos > len alors que la marque est déjà au bout), l'écart vaut 0 et la boucle
 * arrière (do … while (++n != 0)) recule jusqu'à déréférencer le link nul de
 * la sentinelle de début : plantage.
 */
static int MoveMark(TrkMarkPtr m, CLong pos)
{
    int ok;
    CLong n;

    if (pos == m->pos) return 1;
    if (pos >= m->len) {
        pos = m->len;
        ok = 0;
    } else if (pos < 0) {
        pos += m->len;
        if (pos < 0) {
            pos = 0;
            ok = 0;
        } else {
            ok = 1;
        }
    } else {
        ok = 1;
    }
    n = pos - m->pos;
    if (n > 0) {
        do {
            MarkForward(m);
        } while (--n);
    } else {
        do {
            MarkBackward(m);
        } while (++n != 0);
    }
    m->pos = pos;
    return ok;
}

/* 0x3f70 — piste vide : sentinelles de date 0, marque en position 0. */
TrackPtr TrkNew(void)
{
    TrackPtr t;
    MidiEvPtr b = 0, e = 0;
    TrkMarkPtr m = 0;

    t = (TrackPtr)MidiNewCell();
    if (t) {
        b = MidiNewEv(typeSeqNum);
        if (b) {
            e = MidiNewEv(typeEndTrack);
            if (e) {
                m = (TrkMarkPtr)MidiNewCell();
                if (m) {
                    t->begin = b;
                    t->end = e;
                    t->mark = m;
                    t->reserved = 0;
                    m->prev = b;
                    m->next = e;
                    m->pos = 0;
                    m->len = 0;
                    Link(b) = 0;
                    Date(b) = 0;
                    Link(e) = 0;
                    Date(e) = 0;
                    return t;
                }
            }
        }
    }
    /* Échec : tout est libéré, y compris les pointeurs nuls. */
    MidiFreeCell((MidiEvPtr)t);
    MidiFreeEv(b);
    MidiFreeEv(e);
    MidiFreeCell((MidiEvPtr)m);
    return 0;
}

/* 0x3f16 — libère les événements (sentinelles comprises), la marque, la piste. */
void TrkFree(TrackPtr t)
{
    MidiEvPtr e, n;

    if (t) {
        e = t->mark->next;
        do {
            n = Link(e);
            MidiFreeEv(e);
            e = n;
        } while (e);
        e = t->mark->prev;
        do {
            n = Link(e);
            MidiFreeEv(e);
            e = n;
        } while (e);
        MidiFreeCell((MidiEvPtr)t->mark);
        MidiFreeCell((MidiEvPtr)t);
    }
}

/* 0x3d6b — libère les événements hors sentinelles ; durée remise à 0. */
TrackPtr TrkClear(TrackPtr t)
{
    MidiEvPtr e, n, stop;

    if (t) {
        stop = t->end;
        for (e = t->mark->next; e != stop; e = n) {
            n = Link(e);
            MidiFreeEv(e);
        }
        stop = t->begin;
        for (e = t->mark->prev; e != stop; e = n) {
            n = Link(e);
            MidiFreeEv(e);
        }
        t->mark->prev = t->begin;
        t->mark->next = t->end;
        t->mark->pos = 0;
        t->mark->len = 0;
        Date(t->end) = 0;
    }
    return t;
}

/*
 * 0x3de7 — copie complète (événements copiés par MidiCopyEv, marque à la même
 * position). En cas d'échec, tout ce qui a été alloué est libéré et la
 * fonction rend 0. SIC : avec t nul, MidiFreeCell(0) est appelé deux fois.
 */
TrackPtr TrkCopy(TrackPtr t)
{
    TrkMarkPtr m = 0;
    TrackPtr c = 0;
    MidiEvPtr tail, e, cp, n;

    if (!t) goto fail;
    m = (TrkMarkPtr)MidiNewCell();
    if (!m) goto fail;
    c = (TrackPtr)MidiNewCell();
    if (!c) goto fail;
    c->mark = m;
    c->reserved = 0;
    m->next = 0;
    m->prev = 0;

    tail = (MidiEvPtr)&m->next;             /* faux événement : seul link sert */
    cp = 0;
    for (e = t->mark->next; e; e = Link(e)) {
        cp = MidiCopyEv(e);
        if (!cp) goto failcopy;
        Link(tail) = cp;
        tail = cp;
    }
    Link(tail) = 0;
    c->end = cp;                            /* copie de la sentinelle de fin */

    tail = (MidiEvPtr)&m->prev;
    cp = 0;
    for (e = t->mark->prev; e; e = Link(e)) {
        cp = MidiCopyEv(e);
        if (!cp) goto failcopy;
        Link(tail) = cp;
        tail = cp;
    }
    Link(tail) = 0;
    c->begin = cp;                          /* copie de la sentinelle de début */

    m->pos = t->mark->pos;
    m->len = t->mark->len;
    return c;

failcopy:
    Link(tail) = 0;
    for (e = m->next; e; e = n) {
        n = Link(e);
        MidiFreeEv(e);
    }
    for (e = m->prev; e; e = n) {
        n = Link(e);
        MidiFreeEv(e);
    }
fail:
    MidiFreeCell((MidiEvPtr)c);
    MidiFreeCell((MidiEvPtr)m);
    return 0;
}

/* 0x3bbf — nombre d'événements (sentinelles exclues) ; 0 si t est nul. */
CLong TrkLen(TrackPtr t)
{
    return t ? t->mark->len : 0;
}

/* 0x3bd3 — durée de la piste : date de la sentinelle de fin ; 0 si t est nul. */
CULong TrkSize(TrackPtr t)
{
    return t ? Date(t->end) : 0;
}

/*
 * 0x40f0 — fixe la durée de la piste. Allonger est toujours accepté. Pour
 * raccourcir, la marque est d'abord amenée au bout, puis la nouvelle durée
 * n'est acceptée que si elle est STRICTEMENT supérieure à la date du dernier
 * événement (0 pour une piste vide : une piste vide de durée > 0 ne peut pas
 * revenir à 0). Rend la durée finale.
 */
CULong TrkResize(TrackPtr t, CULong size)
{
    if (!t) return 0;
    if (size >= Date(t->end)) {
        Date(t->end) = size;
        return size;
    }
    MoveMark(t->mark, t->mark->len);
    if (size > Date(t->mark->prev)) {
        Date(t->end) = size;
        return size;
    }
    return Date(t->end);
}

/*
 * 0x3be7 — place la marque avant le premier événement de date >= date (jamais
 * au-delà de la sentinelle de fin, ni en deçà de celle de début). Rend la
 * position de la marque ; 0 si t est nul.
 */
CLong TrkFind(TrackPtr t, CULong date)
{
    TrkMarkPtr m;
    MidiEvPtr e, n;

    if (!t) return 0;
    m = t->mark;
    if (Date(m->prev) < date) {
        e = m->next;
        while (date > Date(e) && (n = Link(e))) {
            MarkForward(m);
            m->pos++;
            e = n;
        }
    } else {
        e = m->prev;
        while ((n = Link(e))) {
            MarkBackward(m);
            m->pos--;
            e = n;
            if (date > Date(e)) break;
        }
    }
    return m->pos;
}

/*
 * 0x3c4a — insère e à la date `date` (négative : 0), après les événements de
 * date <= date, et lui donne cette date. Si e va au bout, la durée de la piste
 * est allongée jusqu'à date. La marque finit juste APRÈS e si elle a dû
 * avancer (ou rester), juste AVANT e si elle a dû reculer.
 * Rend t, ou 0 si t ou e est nul.
 */
TrackPtr TrkAddDate(TrackPtr t, CLong date, MidiEvPtr ev)
{
    TrkMarkPtr m;
    MidiEvPtr e, n;
    CULong d;

    if (!t || !ev) return 0;
    m = t->mark;
    d = (date < 0) ? 0 : (CULong)date;      /* cmovns */
    if (Date(m->prev) <= d) {
        e = m->next;
        while (!(d < Date(e)) && (n = Link(e))) {
            MarkForward(m);
            m->pos++;
            e = n;
        }
        Date(ev) = d;
        Link(ev) = m->prev;
        m->prev = ev;
        m->pos++;
        m->len++;
        if (d > Date(m->next)) Date(m->next) = d;
    } else {
        do {                                /* pas de test de nullité */
            MarkBackward(m);
            m->pos--;
        } while (d < Date(m->prev));
        Date(ev) = d;
        Link(ev) = m->next;
        m->next = ev;
        m->len++;
    }
    return t;
}

/*
 * 0x421a — insère e à la position pos (bornée comme dans MoveMark, sans
 * tenir compte de l'échec). La date de e est ramenée dans
 * [date du précédent, date du suivant] pour garder l'ordre ; si e va au bout,
 * c'est au contraire la durée de la piste qui est allongée jusqu'à sa date.
 * e est placé juste après la marque. Rend t (même nul).
 */
TrackPtr TrkAdd(TrackPtr t, CLong pos, MidiEvPtr ev)
{
    TrkMarkPtr m;
    CULong d;

    if (!t || !ev) return t;
    m = t->mark;
    MoveMark(m, pos);
    d = Date(ev);
    if (d > Date(m->next)) {
        if (m->pos == m->len) Date(m->next) = d;
        else                  Date(ev) = Date(m->next);
    } else if (d < Date(m->prev)) {
        Date(ev) = Date(m->prev);
    }
    Link(ev) = m->next;
    m->next = ev;
    m->len++;
    return t;
}

/*
 * 0x42e0 — retire et rend l'événement à la position pos ; 0 si pos est hors
 * bornes (la marque a quand même bougé). SIC : si pos == position actuelle de
 * la marque et que celle-ci est au bout, la sentinelle de fin est retirée.
 * Le link de l'événement rendu n'est pas remis à zéro.
 */
MidiEvPtr TrkRem(TrackPtr t, CLong pos)
{
    TrkMarkPtr m;
    MidiEvPtr e;

    if (!t) return 0;
    m = t->mark;
    if (!MoveMark(m, pos)) return 0;
    e = m->next;
    m->next = Link(e);
    m->len--;
    return e;
}

/*
 * 0x437c — rend l'événement à la position pos, sans le retirer ; 0 si pos est
 * hors bornes. SIC : à pos == len avec la marque déjà au bout, rend la
 * sentinelle de fin.
 */
MidiEvPtr TrkGet(TrackPtr t, CLong pos)
{
    TrkMarkPtr m;

    if (!t) return 0;
    m = t->mark;
    if (!MoveMark(m, pos)) return 0;
    return m->next;
}

/*
 * 0x404c — piste formée des copies des événements de seq, dans l'ordre (sans
 * tri), jusqu'au premier typeEndTrack exclu. La marque finit au bout. La
 * durée est la date de ce typeEndTrack s'il existe, sinon celle du dernier
 * événement copié. Si une copie échoue, la piste est libérée et la fonction
 * rend 0.
 */
TrackPtr Seq2Trk(MidiSeqPtr seq)
{
    TrackPtr t;
    TrkMarkPtr m;
    MidiEvPtr e, c;
    CLong n;

    if (!seq) return 0;
    t = TrkNew();
    if (!t) return 0;
    m = t->mark;
    n = 0;
    for (e = First(seq); e; e = Link(e)) {
        if (EvType(e) == typeEndTrack) break;
        c = MidiCopyEv(e);
        if (!c) break;
        n++;
        Link(c) = m->prev;
        m->prev = c;
    }
    if (!e) {
        m->len = n;
        m->pos = n;
        Date(m->next) = Date(m->prev);
        return t;
    }
    m->len = n;
    m->pos = n;
    if (EvType(e) == typeEndTrack) {
        Date(m->next) = Date(e);
        return t;
    }
    TrkFree(t);
    return 0;
}

/*
 * 0x416e — séquence MidiShare des copies des événements de la piste, marque
 * ramenée à la position 0 ; la copie de la sentinelle de fin (typeEndTrack,
 * datée de la durée) est incluse, pas celle de début. SIC : le résultat de
 * MidiCopyEv n'est pas testé avant MidiAddSeq.
 */
MidiSeqPtr Trk2Seq(TrackPtr t)
{
    MidiSeqPtr seq;
    MidiEvPtr e;

    if (!t) return 0;
    seq = MidiNewSeq();
    if (!seq) return 0;
    MoveMark(t->mark, 0);
    for (e = t->mark->next; e; e = Link(e))
        MidiAddSeq(seq, MidiCopyEv(e));
    return seq;
}
