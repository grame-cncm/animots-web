/**
 * @file MidiShareStub.h
 *
 * Sous-ensemble de l'interface MidiShare dont a besoin le C reconstruit de
 * CLCE.framework (fonctions de partition S…, de piste Trk…).
 *
 * Les dispositions viennent de l'interface CFFI de LispMidi
 * (`Tools/3-Music/1-MidiShare/0-MidiShare-CFFI.lisp`) : `tmidi-ev-1`,
 * `tmidi-seq-1`, et les prototypes `MidiNewEv`, `MidiCopyEv`, `MidiFreeEv`,
 * `MidiNewCell`, `MidiFreeCell`, `MidiNewSeq`, `MidiAddSeq`…
 *
 * Largeur des entiers. Le binaire de 2011 est compilé pour i386, où `long` et
 * les pointeurs font 4 octets. Le C d'origine écrivait `long` et
 * `unsigned long`. Ici, ces deux types sont remplacés par `CLong` et `CULong`,
 * de largeur fixe 32 bits, pour que le C reconstruit garde la même arithmétique
 * (débordements, comparaisons signées ou non) quand on le compile sur une
 * machine 64 bits. Les pointeurs, eux, prennent la taille de la machine : les
 * décalages en octets cités dans les commentaires (+0, +4, +8, +0xc) sont ceux
 * de i386.
 *
 * Ce fichier n'est pas le MidiShare.h d'origine : il n'en garde que ce qui sert.
 */

#ifndef MIDISHARE_STUB_H
#define MIDISHARE_STUB_H

#include <stdint.h>

/* Entiers « long » de i386 : 32 bits. */
typedef int32_t  CLong;
typedef uint32_t CULong;

typedef unsigned char Byte;
/* Boolean de Mac OS (MacTypes.h) : un octet. Le binaire ne teste que %al. */
typedef unsigned char Boolean;

typedef struct TMidiEv  *MidiEvPtr;
typedef struct TMidiSeq *MidiSeqPtr;

/*
 * Événement MidiShare (`tmidi-ev-1`), une cellule de 16 octets sur i386 :
 *   +0   link    événement suivant
 *   +4   date    unsigned long
 *   +8   evType
 *   +9   refNum
 *   +0xa port
 *   +0xb chan
 *   +0xc info    (pour une note : pitch +0xc, vel +0xd, dur +0xe sur 16 bits)
 *
 * Le champ `link` est en tête : le C de CLCE s'en sert pour traiter l'adresse
 * d'un simple champ pointeur comme un faux événement dont seul `link` compte
 * (voir `SCut`, `SCopy`, `SMix`, `SSort`).
 */
typedef struct TMidiEv {
    MidiEvPtr link;
    CULong    date;
    Byte      evType;
    Byte      refNum;
    Byte      port;
    Byte      chan;
    union {
        struct { Byte pitch; Byte vel; short dur; } note;
        struct { Byte numerator; Byte denominator; Byte nClocks; Byte n32nd; } timeSign;
        struct { char ton; Byte mode; Byte unused[1]; } keySign;
        struct { short num; short val; } param;
        struct { short number; short unused; } seqNum;
        short shortFields[1];
        CLong longField;
        CLong tempo;
        Byte  data[3];
        void *linkSE;
        void *linkST;
    } info;
} TMidiEv;

/* Séquence MidiShare (`tmidi-seq-1`). */
typedef struct TMidiSeq {
    MidiEvPtr first;
    MidiEvPtr last;
    void     *undef1;
    void     *undef2;
} TMidiSeq;

/* Accesseurs habituels de MidiShare.h. */
#define Link(e)    ((e)->link)
#define Date(e)    ((e)->date)
#define EvType(e)  ((e)->evType)
#define RefNum(e)  ((e)->refNum)
#define Port(e)    ((e)->port)
#define Chan(e)    ((e)->chan)
#define Pitch(e)   ((e)->info.note.pitch)
#define Vel(e)     ((e)->info.note.vel)
#define Dur(e)     ((e)->info.note.dur)
#define First(s)   ((s)->first)
#define Last(s)    ((s)->last)

/* Types d'événements utilisés. */
enum {
    typeNote     = 0,
    typeKeyOn    = 1,
    typeKeyOff   = 2,
    typeSeqNum   = 134,
    typeEndTrack = 143
};

/* Fonctions MidiShare appelées par CLCE.framework (otool -Iv, tranche i386). */
MidiEvPtr  MidiNewEv(short typeNum);
MidiEvPtr  MidiCopyEv(MidiEvPtr e);
void       MidiFreeEv(MidiEvPtr e);
MidiEvPtr  MidiNewCell(void);
void       MidiFreeCell(MidiEvPtr e);
MidiSeqPtr MidiNewSeq(void);
void       MidiAddSeq(MidiSeqPtr s, MidiEvPtr e);
void       MidiFreeSeq(MidiSeqPtr s);
void       MidiClearSeq(MidiSeqPtr s);

#endif /* MIDISHARE_STUB_H */
