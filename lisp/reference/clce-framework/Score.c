/**
 * @file Score.c
 *
 * Fonctions de partition `S…` de CLCE.framework, réécrites en C à partir du
 * binaire i386 du 17 octobre 2011 (le source d'origine est perdu).
 *
 * Chaque fonction porte l'adresse de son début dans la tranche i386
 * (`nm -arch i386 -gU`). Le code suit le désassemblage instruction par
 * instruction, bizarreries comprises : rien n'est corrigé. Les passages
 * douteux et les anomalies sont signalés par « SIC » ou « INCERTAIN », et
 * repris dans le README.
 *
 * Rappel de la structure (voir CLCE.h) : la partition est un curseur en
 * fermeture éclair. `prev` commence la liste inversée des événements avant le
 * curseur, `next` la liste dans l'ordre des événements après lui ; `pos` compte
 * les événements avant le curseur ; `date` est la date courante, que les pas
 * élémentaires ne mettent pas à jour.
 */

#include "CLCE.h"

/* ------------------------------------------------------------------------ */
/* Pas élémentaires du curseur (écrits en ligne dans le binaire)            */
/* ------------------------------------------------------------------------ */

/* Fait passer `next` avant le curseur. Ne touche pas à la date courante. */
static void StepForward(ScorePtr s)
{
    MidiEvPtr e = s->next;
    s->next = Link(e);
    Link(e) = s->prev;
    s->prev = e;
    s->pos++;
}

/* Fait passer `prev` après le curseur. Ne touche pas à la date courante. */
static void StepBackward(ScorePtr s)
{
    MidiEvPtr e = s->prev;
    s->prev = Link(e);
    Link(e) = s->next;
    s->next = e;
    s->pos--;
}

/* ------------------------------------------------------------------------ */
/* Création et destruction                                                  */
/* ------------------------------------------------------------------------ */

/* 0x30b4 */
ScorePtr SNew(void)
{
    ScorePtr s = (ScorePtr)MidiNewCell();
    if (s) {
        s->prev = 0;
        s->next = 0;
        s->pos = 0;
        s->date = 0;
    }
    return s;
}

/* 0x3095 — pas de test du pointeur nul (SClearAll le déréférence). */
void SFree(ScorePtr s)
{
    SClearAll(s);
    MidiFreeCell((MidiEvPtr)s);
}

/* 0x2e84 — libère tous les événements ; pas de test du pointeur nul. */
void SClearAll(ScorePtr s)
{
    MidiEvPtr e, n;

    for (e = s->prev; e; e = n) {
        n = Link(e);
        MidiFreeEv(e);
    }
    for (e = s->next; e; e = n) {
        n = Link(e);
        MidiFreeEv(e);
    }
    s->prev = 0;
    s->next = 0;
    s->pos = 0;
    s->date = 0;
}

/* ------------------------------------------------------------------------ */
/* Information                                                              */
/* ------------------------------------------------------------------------ */

/* 0x2a51 */
CLong SCurDate(ScorePtr s)
{
    return (CLong)s->date;
}

/* 0x2a5c */
CLong SPrevPos(ScorePtr s)
{
    return s->pos;
}

/* 0x2a66 */
CLong SNextPos(ScorePtr s)
{
    return s->pos + 1;
}

/* 0x2a71 */
MidiEvPtr SPrevEv(ScorePtr s)
{
    return s->prev;
}

/* 0x2a7c */
MidiEvPtr SNextEv(ScorePtr s)
{
    return s->next;
}

/*
 * 0x2a87 — compte les événements sélectionnés après le curseur, de date
 * strictement inférieure à date courante + dur, au plus len. Ne bouge pas.
 */
CLong SSize(ScorePtr s, SelectProc sel, CLong dur, CLong len)
{
    CLong n = 0;
    CULong end;
    MidiEvPtr e;

    if (!s || dur <= 0 || len <= 0) return 0;
    end = (CULong)dur + s->date;            /* addition sur 32 bits, puis    */
    for (e = s->next;                       /* comparaison non signée        */
         e && Date(e) < end && n < len;
         e = Link(e)) {
        if (!sel || sel(e)) n++;
    }
    return n;
}

/*
 * 0x2ae1 — durée du segment. Sans `full`, c'est l'écart entre la date courante
 * et la date du DERNIER événement sélectionné (écrasée à chaque fois, pas un
 * maximum). Avec `full`, c'est le maximum (signé, à partir de 0) de ces écarts,
 * la durée d'une note (typeNote) étant ajoutée à sa date.
 */
CLong SDuration(ScorePtr s, SelectProc sel, CLong dur, CLong len, CLong full)
{
    CLong n = 0, d = 0;
    CULong d0, end, t;
    MidiEvPtr e;

    if (!s || dur <= 0 || len <= 0) return 0;
    d0 = s->date;
    end = (CULong)dur + d0;
    for (e = s->next; e && Date(e) < end && n < len; e = Link(e)) {
        if (sel && !sel(e)) continue;
        n++;
        t = Date(e);
        if (full) {
            /* movzwl : la durée est lue comme un entier NON signé de 16 bits */
            if (EvType(e) == typeNote) t += (unsigned short)Dur(e);
            if (d < (CLong)(t - d0)) d = (CLong)(t - d0);
        } else {
            d = (CLong)(t - d0);
        }
    }
    return d;
}

/* ------------------------------------------------------------------------ */
/* Déplacements                                                             */
/* ------------------------------------------------------------------------ */

/*
 * 0x2c30 — place le curseur avant le premier événement de date >= date (une
 * date négative vaut 0), et fixe la date courante à cette date, qu'un
 * événement s'y trouve ou non. Rend la date.
 * On recule OU on avance, jamais les deux : la partition est supposée triée.
 */
CLong SGoBeginDate(ScorePtr s, CLong date)
{
    CULong d = (date < 0) ? 0 : (CULong)date;     /* cmovns */
    MidiEvPtr e = s->prev;

    if (e && Date(e) >= d) {
        do {
            StepBackward(s);
        } while (s->prev && Date(s->prev) >= d);
    } else {
        while (s->next && Date(s->next) < d) StepForward(s);
    }
    s->date = d;
    return (CLong)d;
}

/*
 * 0x2ce4 — place le curseur après le dernier événement de date <= date (une
 * date négative vaut 0), et fixe la date courante à cette date. Rend la date.
 */
CLong SGoEndDate(ScorePtr s, CLong date)
{
    CULong d = (date < 0) ? 0 : (CULong)date;     /* cmovns */
    MidiEvPtr e = s->next;

    if (e && Date(e) <= d) {
        do {
            StepForward(s);
        } while (s->next && Date(s->next) <= d);
    } else {
        while (s->prev && Date(s->prev) > d) StepBackward(s);
    }
    s->date = d;
    return (CLong)d;
}

/*
 * 0x2d41 — se place avant la position `pos`.
 *
 * Sans sélection : place le curseur de sorte que SNextPos == pos (bornée au
 * début et à la fin de la partition), en partant de la position actuelle.
 *
 * Avec sélection : revient au début, puis avance tant que le nombre
 * d'événements sélectionnés rencontrés, celui sous le curseur compris, reste
 * inférieur à pos - 1. Le curseur s'arrête donc AVANT le (pos-1)-ième
 * événement sélectionné ; pour pos <= 1, il reste au début, mais `sel` est
 * quand même appelée une fois sur le premier événement. Le résultat de `sel`
 * est retranché tel quel (movzbl %al : 0 à 255).
 *
 * Dans les deux cas, la date courante devient celle de l'événement suivant,
 * à défaut celle du précédent, à défaut 0. Rend SNextPos.
 */
CLong SGoBeforePos(ScorePtr s, SelectProc sel, CLong pos)
{
    CLong n;
    MidiEvPtr e;

    if (sel) {
        while (s->prev) StepBackward(s);
        n = pos - 1;
        while ((e = s->next)) {
            n -= sel(e);
            if (n <= 0) break;
            StepForward(s);
        }
    } else {
        n = (pos - 1) - s->pos;
        if (n >= 0) {
            while (s->next) {
                if (--n == -1) break;
                StepForward(s);
            }
        } else {
            while (s->prev) {
                if (++n == 1) break;
                StepBackward(s);
            }
        }
    }
    if (s->next)      s->date = Date(s->next);
    else if (s->prev) s->date = Date(s->prev);
    else              s->date = 0;
    return s->pos + 1;
}

/*
 * 0x2e0e — place le curseur de sorte que SPrevPos == pos (bornée). La date
 * courante devient celle de l'événement PRÉCÉDENT, à défaut celle du suivant,
 * à défaut 0 (ordre inverse de SGoBeforePos). Rend SNextPos.
 */
CLong SGoAfterPos(ScorePtr s, CLong pos)
{
    CLong n = pos - s->pos;

    if (n >= 0) {
        while (s->next) {
            if (--n == -1) break;
            StepForward(s);
        }
    } else {
        while (s->prev) {
            if (++n == 1) break;
            StepBackward(s);
        }
    }
    if (s->prev)      s->date = Date(s->prev);
    else if (s->next) s->date = Date(s->next);
    else              s->date = 0;
    return s->pos + 1;
}

/*
 * 0x2c8d — à la date courante, avance sur les événements NON sélectionnés
 * (tous si sel est nul) dont la date est égale à la date courante, en en
 * examinant au plus len ; s'arrête avant le premier événement sélectionné.
 * La date courante n'est pas modifiée. Rend SNextPos.
 */
CLong SMoveAtDate(ScorePtr s, SelectProc sel, CLong len)
{
    CULong d = s->date;
    MidiEvPtr e;

    while ((e = s->next) && Date(e) == d && --len != -1 && (!sel || !sel(e)))
        StepForward(s);
    return s->pos + 1;
}

/* ------------------------------------------------------------------------ */
/* Lecture, écriture                                                        */
/* ------------------------------------------------------------------------ */

/*
 * 0x2ba4 — rend l'événement suivant et passe le curseur après lui. La date
 * courante devient celle du NOUVEL événement suivant, s'il existe (sinon elle
 * ne change pas).
 */
MidiEvPtr SForwardRead(ScorePtr s)
{
    MidiEvPtr e = s->next;

    if (e) {
        s->next = Link(e);
        Link(e) = s->prev;
        s->prev = e;
        s->pos++;
        if (s->next) s->date = Date(s->next);
    }
    return e;
}

/*
 * 0x2b77 — rend l'événement précédent et passe le curseur avant lui. SIC : la
 * date courante devient celle du NOUVEL événement PRÉCÉDENT, s'il existe (et
 * non celle de l'événement rendu, désormais le suivant).
 */
MidiEvPtr SBackwardRead(ScorePtr s)
{
    MidiEvPtr e = s->prev;

    if (e) {
        s->prev = Link(e);
        Link(e) = s->next;
        s->next = e;
        s->pos--;
        if (s->prev) s->date = Date(s->prev);
    }
    return e;
}

/*
 * 0x2bd1 — insère e avant le curseur, à la date courante (sa date est
 * écrasée). Le curseur reste après e. Rend SNextPos. Pas de test de nullité.
 */
CLong SForwardWrite(ScorePtr s, MidiEvPtr e)
{
    Date(e) = s->date;
    Link(e) = s->prev;
    s->prev = e;
    return ++s->pos + 1;
}

/*
 * 0x2bf4 — insère e après le curseur, à la date courante (sa date est
 * écrasée). Le curseur reste avant e. Rend SNextPos.
 */
CLong SBackwardWrite(ScorePtr s, MidiEvPtr e)
{
    Date(e) = s->date;
    Link(e) = s->next;
    s->next = e;
    return s->pos + 1;
}

/*
 * 0x2c10 — retire l'événement suivant et le rend. SIC : son champ link n'est
 * pas remis à zéro. La date courante devient celle du nouvel événement
 * suivant, s'il existe. pos ne change pas.
 */
MidiEvPtr SRemoveEv(ScorePtr s)
{
    MidiEvPtr e = s->next;

    if (e) {
        s->next = Link(e);
        if (s->next) s->date = Date(s->next);
    }
    return e;
}

/* ------------------------------------------------------------------------ */
/* Couper, copier, coller                                                   */
/* ------------------------------------------------------------------------ */

/*
 * 0x3001 — vide dst, puis y copie (MidiCopyEv) les événements sélectionnés du
 * segment qui suit le curseur de s, leurs dates ramenées à la date courante
 * de s. Rend le nombre d'événements copiés. dst a son curseur au début, date 0.
 * SIC : dst est vidé AVANT la lecture de s ; si dst == s, s est vidé et rien
 * n'est copié.
 */
CLong SCopy(ScorePtr s, ScorePtr dst, SelectProc sel, CLong dur, CLong len)
{
    CLong n;
    CULong d0, end;
    MidiEvPtr tail, e, c;

    if (!s || !dst || dur <= 0 || len <= 0) return 0;
    SClearAll(dst);
    d0 = s->date;
    end = (CULong)dur + d0;
    tail = (MidiEvPtr)&dst->next;           /* faux événement : seul link sert */
    n = 0;
    for (e = s->next; e && Date(e) < end && n < len; e = Link(e)) {
        if (sel && !sel(e)) continue;
        c = MidiCopyEv(e);
        if (c) {
            n++;
            Date(c) -= d0;
            Link(tail) = c;
            tail = c;
        }
    }
    Link(tail) = 0;
    return n;
}

/*
 * 0x2edb — comme SCopy, mais déplace les événements au lieu de les copier.
 *
 * SIC (vérifié aussi sur la tranche ppc, registre r29) : la fonction de
 * sélection reçoit l'événement qui PRÉCÈDE le candidat parmi ceux qui restent
 * dans s, et non le candidat. Au premier tour, ce « précédent » est l'adresse
 * du champ next de la partition, vue comme un événement : son link est
 * s->next, ses autres champs débordent de la cellule (contenu indéterminé).
 *
 * La date courante et la position de s ne changent pas. Rend le nombre
 * d'événements coupés. SIC : s->next est lu avant SClearAll(dst) ; si dst == s,
 * les événements lus ont été libérés.
 */
CLong SCut(ScorePtr s, ScorePtr dst, SelectProc sel, CLong dur, CLong len)
{
    CLong n;
    CULong d0, end;
    MidiEvPtr prev, e, tail, next;

    if (!s || !dst || dur <= 0 || len <= 0) return 0;
    d0 = s->date;
    end = (CULong)dur + d0;
    prev = (MidiEvPtr)&s->next;             /* faux événement : seul link sert */
    e = s->next;
    SClearAll(dst);
    tail = (MidiEvPtr)&dst->next;
    n = 0;
    while (e && Date(e) < end && n < len) {
        if (!sel || sel(prev)) {            /* SIC : prev, pas e */
            next = Link(e);
            Link(prev) = next;
            n++;
            Date(e) -= d0;
            Link(tail) = e;
            tail = e;
            e = next;
        } else {
            prev = e;
            e = Link(e);
        }
    }
    Link(tail) = 0;
    return n;
}

/*
 * 0x2f85 — coupe le segment (SCut sans sélection) vers dst, puis recule de
 * `dur` la date de tous les événements restants après le curseur, pour
 * refermer le trou.
 *
 * Si dur > 200 000 000 (0xBEBC200, comparaison signée), le décalage devient
 * date(s->next) - date courante : le premier événement restant vient à la
 * date courante. SIC : s->next n'est pas testé ; s'il est nul (tout a été
 * coupé jusqu'à la fin), le binaire lit l'adresse 4 et plante.
 * Rend le résultat de SCut.
 */
CLong SSplice(ScorePtr s, ScorePtr dst, CLong dur, CLong len)
{
    CULong d0;
    CLong n;
    MidiEvPtr e;

    if (!s || !dst || dur <= 0 || len <= 0) return 0;
    d0 = s->date;
    n = SCut(s, dst, 0, dur, len);
    if (dur > 200000000)
        dur = (CLong)(Date(s->next) - d0);  /* SIC : pas de test de nullité */
    for (e = s->next; e; e = Link(e))
        Date(e) -= (CULong)dur;
    return n;
}

/*
 * 0x351f — mélange dans s, à partir de sa date courante, les copies des
 * événements sélectionnés de src de date < dur (dates de src comptées depuis
 * 0), au plus len. src est d'abord ramenée au début (date 0).
 *
 * La copie passe par trs (si non nul), puis reçoit + date courante de s, puis
 * est insérée après le curseur de s, APRÈS les événements de même date déjà
 * présents ; les copies successives de même date gardent l'ordre de src.
 * Le pointeur d'insertion ne fait qu'avancer : src est supposée triée.
 * Si trs a changé au moins une date, SSort(s) est appelé à la fin.
 * Rend le nombre d'événements insérés.
 */
CLong SMix(ScorePtr s, ScorePtr src, SelectProc sel, TransformProc trs, CLong dur, CLong len)
{
    CULong d0, old;
    MidiEvPtr ins, cur, e, c;
    CLong n;
    Boolean changed;

    if (!s || !src || dur <= 0 || len <= 0) return 0;
    d0 = s->date;
    while (src->prev) StepBackward(src);
    src->date = 0;
    ins = (MidiEvPtr)&s->next;              /* faux événement : seul link sert */
    cur = s->next;
    n = 0;
    changed = 0;
    for (e = src->next; e && Date(e) < (CULong)dur && n < len; e = Link(e)) {
        if (sel && !sel(e)) continue;
        c = MidiCopyEv(e);
        if (!c) continue;
        if (trs) {
            old = Date(c);
            trs(c);
            if (old != Date(c)) changed = 1;
        }
        Date(c) += d0;
        while (cur && Date(c) >= Date(cur)) {
            ins = cur;
            cur = Link(cur);
        }
        n++;
        Link(ins) = c;
        Link(c) = cur;
        ins = c;
    }
    if (changed) SSort(s);
    return n;
}

/*
 * 0x3647 — recule de `dur` (ajoute dur à la date de) tous les événements après
 * le curseur de s, puis appelle SMix avec les mêmes arguments (saut terminal).
 * SIC : src n'est pas testée avant le décalage ; si src est nulle, le décalage
 * a lieu et SMix rend 0.
 */
CLong SInsert(ScorePtr s, ScorePtr src, SelectProc sel, TransformProc trs, CLong dur, CLong len)
{
    MidiEvPtr e;

    if (!s || dur <= 0) return 0;
    for (e = s->next; e; e = Link(e))
        Date(e) += (CULong)dur;
    return SMix(s, src, sel, trs, dur, len);
}

/* ------------------------------------------------------------------------ */
/* Transformations                                                          */
/* ------------------------------------------------------------------------ */

/*
 * 0x348a — applique trs aux événements sélectionnés du segment qui suit le
 * curseur. ATTENTION à l'ordre des arguments : (s, trs, sel, dur, len), alors
 * que la déclaration CFFI les nomme (score sel trs dur len) ; les appels Lisp
 * passent bien c-transform en deuxième. trs nul : rend 0 sans rien faire.
 * La borne de date est lue AVANT l'appel de trs. Pas de test de len <= 0 (la
 * boucle ne tourne simplement pas). Si une date a changé, SSort(s).
 * Rend le nombre d'événements transformés.
 */
CLong STransform(ScorePtr s, TransformProc trs, SelectProc sel, CLong dur, CLong len)
{
    CLong n = 0;
    Boolean changed = 0;
    CULong end, old;
    MidiEvPtr e;

    if (!s || !trs || dur <= 0) return 0;
    end = (CULong)dur + s->date;
    for (e = s->next; e && (old = Date(e)) < end && n < len; e = Link(e)) {
        if (sel && !sel(e)) continue;
        n++;
        trs(e);
        if (old != Date(e)) changed = 1;
    }
    if (changed) SSort(s);
    return n;
}

/* Octet i (0 = adresse la plus basse) du champ date, tel qu'en mémoire. */
#define DateByte(e, i) (((Byte *)&Date(e))[i])

/*
 * 0x331c — tri radix des événements par date, en 4 passes de 256 paniers.
 *
 * SIC, et c'est important : les passes lisent les octets 7, 6, 5 puis 4 de
 * l'événement, c'est-à-dire les octets 3, 2, 1 puis 0 du champ date en
 * mémoire (même chose sur la tranche ppc). En gros-boutiste (ppc), c'est un
 * tri radix correct, poids faible d'abord. En petit-boutiste (i386), la
 * dernière passe, qui décide, porte sur l'octet de POIDS FAIBLE : la clé de
 * tri devient la date aux octets inversés. Sur i386, une date 256 passe
 * avant une date 1.
 *
 * Première passe : la liste après le curseur (dans l'ordre), puis la liste
 * avant le curseur (dans l'ordre inverse, du curseur vers le début). À dates
 * égales, l'ordre final est donc : les événements qui étaient après le
 * curseur, dans leur ordre, puis ceux qui étaient avant, à l'envers.
 *
 * Enfin le curseur est remis au début, puis avancé avant le premier
 * événement de date >= ancienne date courante (bornée à 0 si négative).
 */
void SSort(ScorePtr s)
{
    MidiEvPtr head[256];
    MidiEvPtr tail[256];
    MidiEvPtr e, n, list, last;
    CLong d;
    int i, j;

    for (i = 0; i < 256; i++) {
        head[i] = 0;
        tail[i] = (MidiEvPtr)&head[i];      /* faux événement : seul link sert */
    }
    for (e = s->next; e; e = n) {
        n = Link(e);
        j = DateByte(e, 3);
        Link(tail[j]) = e;
        tail[j] = e;
    }
    for (e = s->prev; e; e = n) {
        n = Link(e);
        j = DateByte(e, 3);
        Link(tail[j]) = e;
        tail[j] = e;
    }
    i = 3;
    for (;;) {
        last = tail[0];
        for (j = 1; j < 256; j++) {
            if (head[j]) {
                Link(last) = head[j];
                last = tail[j];
                head[j] = 0;
                tail[j] = (MidiEvPtr)&head[j];
            }
        }
        Link(last) = 0;
        list = head[0];
        head[0] = 0;
        if (--i < 0) break;
        tail[0] = (MidiEvPtr)&head[0];
        for (e = list; e; e = n) {
            n = Link(e);
            j = DateByte(e, i);
            Link(tail[j]) = e;
            tail[j] = e;
        }
    }

    d = (CLong)s->date;
    s->prev = 0;
    s->next = list;
    s->pos = 0;
    s->date = 0;
    if (d < 0) d = 0;                       /* cmovns */
    while (s->next && Date(s->next) < (CULong)d) StepForward(s);
    s->date = (CULong)d;
}

/* Une note en attente correspond-elle à la fin de note `off` ? */
static int MatchOn(MidiEvPtr on, MidiEvPtr off, Byte pitch)
{
    /* i386 : comparaison des octets port et chan d'un coup (mot de 32 bits
       aux octets bas effacés par xorw) ; ppc : lhz à +0xa. */
    return on && Pitch(on) == pitch && Port(on) == Port(off) && Chan(on) == Chan(off);
}

/*
 * 0x30e0 — remplace chaque couple (KeyOn, KeyOff) par une note (typeNote).
 *
 * Le curseur revient au début, la date courante est mise à 0, puis la
 * partition est parcourue jusqu'au bout. Les KeyOn de vélocité non nulle sont
 * rangés dans une table de 512 cases, à l'indice ((pitch << 4) | chan) & 0x1FF,
 * en sondant vers le bas (indice - 1, modulo 512) si la case est prise. Au-delà
 * de 512 KeyOn en attente, les suivants restent des KeyOn.
 *
 * Un KeyOff, ou un KeyOn de vélocité nulle, cherche dans la table, à partir de
 * son indice et vers le bas, en faisant le tour complet, le premier KeyOn de
 * même pitch, même port et même chan. S'il le trouve : le KeyOn devient
 * typeNote, sa durée = (short)(date du KeyOff - date du KeyOn), tronquée sur
 * 16 bits sans plafond ; le KeyOff est retiré et libéré. Sinon le KeyOff reste.
 *
 * À la fin, le curseur est au bout de la partition, pos = nombre d'événements
 * restants, mais SIC la date courante vaut toujours 0.
 * Rend le nombre de notes formées (l'interface Lisp l'ignore).
 */
CLong SMatchKeyOff(ScorePtr s)
{
    MidiEvPtr tab[512];
    MidiEvPtr e, on;
    CLong n, free;
    int i, k, key;
    Byte pitch;

    if (!s) return 0;
    for (i = 0; i < 512; i++) tab[i] = 0;
    while (s->prev) StepBackward(s);
    s->date = 0;
    n = 0;
    free = 512;

    while ((e = s->next)) {
        if (EvType(e) == typeKeyOn && Vel(e) != 0) {
            if (free > 0) {
                k = ((Pitch(e) << 4) | Chan(e)) & 0x1FF;
                while (tab[k]) k = (k - 1) & 0x1FF;
                free--;
                tab[k] = e;
            }
            StepForward(s);
        } else if (EvType(e) == typeKeyOff || (EvType(e) == typeKeyOn && Vel(e) == 0)) {
            pitch = Pitch(e);
            key = ((pitch << 4) | Chan(e)) & 0x1FF;
            for (k = key; k >= 0; k--)
                if (MatchOn(tab[k], e, pitch)) goto found;
            for (k = 0x1FF; k > key; k--)
                if (MatchOn(tab[k], e, pitch)) goto found;
            StepForward(s);
            continue;
        found:
            n++;
            on = tab[k];
            tab[k] = 0;
            free++;
            EvType(on) = typeNote;
            Dur(on) = (short)(unsigned short)(Date(e) - Date(on));
            s->next = Link(e);
            MidiFreeEv(e);
        } else {
            StepForward(s);
        }
    }
    return n;
}
