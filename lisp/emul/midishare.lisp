;;;; -*- coding: utf-8 -*-
;;;; Émulation de MidiShare en Lisp : remplace 1-MidiShare/0-MidiShare-CFFI.lisp.
;;;;
;;;; Mêmes noms et mêmes conventions que l'interface CFFI d'origine : un booléen passé à
;;;; MidiShare vaut -1 ou 0 (un char C), un booléen rendu est un entier où 0 vaut faux, un
;;;; numéro de référence d'application est un entier, à partir de 1 pour les applications
;;;; (0 désigne MidiShare lui-même, c'est-à-dire les ports physiques). Le pointeur nul devient
;;;; NIL.
;;;;
;;;; Référence : le source C de MidiShare (GRAME, licence MPL 2.0), et non sa documentation.
;;;; Chaque fonction cite le fichier C qu'elle suit (src/common/Memory/msEvents.c, msSeq.c,
;;;; Kernel/msHandler.c, Sorter/msSorter.c, Clients/msTasks.c, msXmtRcv.c, msConnx.c,
;;;; msMail.c, et le pilote macOS msMidiInOut.c avec lib/EventToMidiStream.c). La disposition
;;;; des événements est celle de MidiShare en 2013 sur i386, que déclare l'interface CFFI :
;;;; une cellule de 16 octets dont la partie info fait 4 octets, avec une durée de note sur
;;;; 16 bits (short), lue avec son signe.
;;;;
;;;; Temps. MidiShare avance d'un tic par milliseconde. L'émulation n'est réveillée qu'aux
;;;; dates où il y a quelque chose à faire, mais traite chaque date comme un tic de MidiShare :
;;;; les événements prêts y sont distribués dans l'ordre du trieur (un événement en retard
;;;; part au tic suivant, avant ceux qui étaient déjà prévus pour ce tic ; à date égale,
;;;; l'ordre d'envoi), puis les alarmes de réception sont appelées. Deux horloges :
;;;;  - réelle (par défaut) : un processus « horloge MidiShare » attend la prochaine date ;
;;;;  - simulée : rien ne bouge tant qu'on n'appelle pas avancer-jusqua, qui traite tous les
;;;;    tics jusqu'à la date demandée dans le processus appelant (tests, endurance accélérée).
;;;;
;;;; Sortie. Ce que reçoit MidiShare lui-même (numéro 0) part vers le pilote, comme le faisait
;;;; le pilote CoreMIDI de MidiShare : chaque événement est traduit en octets MIDI, et une note
;;;; part en key-on, puis en key-on de vélocité nulle après sa durée. Les octets sont remis à
;;;; la fonction *sortie* ; sans elle, rien ne sort. Le pilote CoreMIDI de l'étape 5 du plan
;;;; s'y branchera.
;;;;
;;;; Ce qui reste en bouchon : synchronisation et SMPTE, pilotes et « slots » de MidiShare 1.9.
;;;; CLCE ne fait que les référencer.

(in-package :midishare)

(declaim (ftype function assurer-horloge sortie-pilote duree-c))

;;; ------------------------------------------------------------------ outils de l'émulation

(defmacro a-emuler (raison &rest noms)
  "Définit chaque fonction de NOMS comme un bouchon qui signale qu'elle reste à écrire, et pourquoi
(RAISON, par exemple \"étape 2 du plan\")."
  `(progn
     ,@(loop for nom in noms
             collect `(defun ,nom (&rest arguments)
                        (declare (ignore arguments))
                        (error "Émulation : ~S n'est pas encore écrit (~A)." ',nom ,raison)))))

(defvar *verrou*
  #+lispworks (mp:make-lock :name "MidiShare émulé")
  #+sbcl (sb-thread:make-mutex :name "MidiShare émulé")
  "Verrou de l'émulation. Il remplace le masquage des interruptions de 2013 : l'ordonnanceur
de l'émulation est un processus à part, qu'il faut exclure, et non une interruption.")

(defmacro avec-verrou (&body corps)
  "Exécute CORPS en tenant le verrou de l'émulation, qui peut être repris par le même processus."
  #+lispworks `(mp:with-lock (*verrou*) ,@corps)
  #+sbcl `(sb-thread:with-recursive-lock (*verrou*) ,@corps)
  #-(or lispworks sbcl) `(progn ,@corps))

(defvar *signal*
  #+lispworks (mp:make-condition-variable :name "horloge MidiShare")
  #+sbcl (sb-thread:make-waitqueue :name "horloge MidiShare")
  "Réveille le processus de l'horloge quand une date plus proche est planifiée.")

(defun attendre (secondes)
  "Libère le verrou (tenu une seule fois) et attend un réveil, ou SECONDES (NIL : sans limite)."
  #+lispworks (mp:condition-variable-wait *signal* *verrou* :timeout secondes)
  ;; SBCL rend NIL sans reprendre le verrou quand le délai expire : on le reprend alors.
  #+sbcl (unless (sb-thread:condition-wait *signal* *verrou* :timeout secondes)
           (unless (sb-thread:holding-mutex-p *verrou*)
             (sb-thread:grab-mutex *verrou*)))
  #-(or lispworks sbcl) (declare (ignore secondes)))

(defun reveiller ()
  "Réveille le processus de l'horloge (appelé en tenant le verrou)."
  #+lispworks (mp:condition-variable-signal *signal*)
  #+sbcl (sb-thread:condition-notify *signal*))

(defun lancer-fil (nom fonction)
  "Lance FONCTION dans un nouveau processus nommé NOM."
  #+lispworks (mp:process-run-function nom '() fonction)
  #+sbcl (sb-thread:make-thread fonction :name nom)
  #-(or lispworks sbcl) (error "Pas de processus dans cette implémentation (~A)." nom))

(defun attendre-fin-fil (fil)
  "Attend la fin du processus FIL."
  #+lispworks (loop while (mp:process-alive-p fil) do (sleep 0.005))
  #+sbcl (sb-thread:join-thread fil :default nil)
  #-(or lispworks sbcl) fil)

(defun vrai-p (s)
  "Un booléen passé à MidiShare : -1, 1 ou T sont vrais, 0 et NIL faux."
  (not (or (null s) (eql s 0))))

(defun booleen (x)
  "Un booléen rendu par MidiShare : 1 ou 0."
  (if x 1 0))

(defun octet (v)
  "V tronqué à un octet, comme une affectation C à un champ Byte. V doit être un entier."
  (ldb (byte 8 0) v))

(defun s16 (u)
  "L'entier sans signe U de 16 bits lu comme un short C."
  (if (>= u #x8000) (- u #x10000) u))

(defun s32 (u)
  "L'entier sans signe U de 32 bits lu comme un long C de i386."
  (if (>= u #x80000000) (- u #x100000000) u))

(defvar *journal* *error-output*
  "Flux des messages de l'émulation (erreurs attrapées dans l'horloge).")

(defvar *erreurs* 0
  "Nombre d'erreurs attrapées dans une tâche, une alarme ou le pilote depuis le chargement.")

(defun proteger (contexte fonction &rest arguments)
  "Appelle FONCTION sur ARGUMENTS. Une erreur est attrapée, comptée et signalée (« ATTENTION »)
au lieu d'arrêter l'horloge : en 2013, une erreur Lisp dans un rappel C était de même rattrapée
(midishare-callback)."
  (handler-case (apply fonction arguments)
    (error (c)
      (incf *erreurs*)
      (ignore-errors
       (format *journal* "~&;; ATTENTION MidiShare émulé : erreur dans ~A : ~A~%" contexte c)
       (force-output *journal*))
      nil)))

;;; ------------------------------------------------------------------ constantes (d'origine)

;;; Constant definitions for every type of MidiShare event

(defconstant typeNote          0 "note with pitch, velocity and duration")
(defconstant typeKeyOn         1 "key on with pitch and velocity")
(defconstant typeKeyOff        2 "key off with pitch and velocity")
(defconstant typeKeyPress      3 "key pressure with pitch and pressure value")
(defconstant typeCtrlChange    4 "control change with control number and control value")
(defconstant typeProgChange    5 "program change with program number")
(defconstant typeChanPress     6 "channel pressure with pressure value")
(defconstant typePitchWheel    7 "pitch bend with lsb and msb of the 14-bit value")
(defconstant typePitchBend     7 "pitch bender with lsb and msb of the 14-bit value")
(defconstant typeSongPos       8 "song position with lsb and msb of the 14-bit position")
(defconstant typeSongSel       9 "song selection with a song number")
(defconstant typeClock        10 "clock request (no argument)")
(defconstant typeStart        11 "start request (no argument)")
(defconstant typeContinue     12 "continue request (no argument)")
(defconstant typeStop         13 "stop request (no argument)")
(defconstant typeTune         14 "tune request (no argument)")
(defconstant typeActiveSens   15 "active sensing code (no argument)")
(defconstant typeReset        16 "reset request (no argument)")
(defconstant typeSysEx        17 "system exclusive with any number of data bytes. Leading $F0 and tailing $F7 are automatically supplied by MidiShare and MUST NOT be included by the user")
(defconstant typeStream       18 "special event with any number of unprocessed data/status bytes")
(defconstant typePrivate      19 "private event for internal use with 4 32-bits arguments")
(defconstant typeProcess     128 "interrupt level task with a function adress and 3 32-bits args")
(defconstant typeDProcess    129 "foreground task with a function address and 3 32-bits arguments")
(defconstant typeQFrame      130 "quarter frame message with a type from 0 to 7 and a value")
(defconstant typeCtrl14b     131)
(defconstant typeNonRegParam 132)
(defconstant typeRegParam    133)
(defconstant typeSeqNum      134)
(defconstant typeTextual     135)
(defconstant typeCopyright   136)
(defconstant typeSeqName     137)
(defconstant typeInstrName   138)
(defconstant typeLyric       139)
(defconstant typeMarker      140)
(defconstant typeCuePoint    141)
(defconstant typeChanPrefix  142)
(defconstant typeEndTrack    143)
(defconstant typeTempo       144)
(defconstant typeSMPTEOffset 145)
(defconstant typeTimeSign    146)
(defconstant typeKeySign     147)
(defconstant typeSpecific    148)
(defconstant typePortPrefix  149)
(defconstant typeRcvAlarm    150)
(defconstant typeApplAlarm   151)
(defconstant typeReserved    152)
(defconstant typedead        255)
;;; Constant definition for every MidiShare error code
(defconstant MIDIerrSpace   -1 "too many applications")
(defconstant MIDIerrRefNu   -2 "bad reference number")
(defconstant MIDIerrBadType -3 "bad event type")
(defconstant MIDIerrIndex   -4 "bad index")
;;; Constant definition for the Macintosh serial ports
(defconstant ModemPort   0 "Macintosh modem port")
(defconstant PrinterPort 1 "Macintosh printer port")
;;; Constant definition for the synchronisation modes
(defconstant MidiExternalSync #x8000
  "Bit-15 set for external synchronisation")
(defconstant MidiSyncAnyPort  #x4000
  "Bit-14 set for synchronisation on any port")
;;; Constant definition for SMPTE frame format
(defconstant smpte24fr 0 "24 frame/sec")
(defconstant smpte25fr 1 "25 frame/sec")
(defconstant smpte29fr 2 "29 frame/sec (30 drop frame)")
(defconstant smpte30fr 3 "30 frame/sec")
;;; Constant definition for MidiShare world changes
(defconstant MIDIOpenAppl     1 "application was opened")
(defconstant MIDICloseAppl    2 "application was closed")
(defconstant MIDIChgName      3 "application name was changed")
(defconstant MIDIChgConnect   4 "connection was changed")
(defconstant MIDIOpenModem    5 "Modem port was opened") ; obsolete
(defconstant MIDICloseModem   6 "Modem port was closed") ; obsolete
(defconstant MIDIOpenPrinter  7 "Printer port was opened")
(defconstant MIDIClosePrinter 8 "Printer port was closed")
(defconstant MIDISyncStart    9 "SMPTE synchronisation just start")
(defconstant MIDISyncStop    10 "SMPTE synchronisation just stop")
(defconstant MIDIChangeSync     10)
(defconstant MIDIOpenDriver     11)
(defconstant MIDICloseDriver    12)
(defconstant MIDIAddSlot        13)
(defconstant MIDIRemoveSlot     14)
(defconstant MIDIChgSlotConnect 15)
(defconstant MIDIChgSlotName    16)

;;; ------------------------------------------------------------------ MidiShare présent

(defvar *midishare* nil "Vrai une fois MidiShare « chargé » (midishare-framework).")

(defun midishare-framework ()
  "Tenait lieu de chargement de la bibliothèque MidiShare : il n'y a plus rien à charger."
  (setq *midishare* t))

(defun MidiShare ()
  "returns true if MidiShare is installed"
  (if (null *midishare*) 0 1))

(defun MidiGetVersion ()
  "Version de MidiShare émulée, en centièmes (186 = 1.86, dernière version de 2013)."
  186)

(defun nullptrp (x)
  "Le pointeur nul de l'émulation est NIL."
  (null x))

(defun nullptr ()
  "Le pointeur nul de l'émulation est NIL."
  nil)

;;; ------------------------------------------------------------------ mémoire

;;; Le ramasse-miettes de Lisp tient lieu de la mémoire de cellules de MidiShare. Les
;;; fonctions qui la mesurent rendent une grande quantité constante, pour que les tests de
;;; place (open-play-session : MidiFreeSpace <= 100000 → MidiGrowSpace) ne fassent rien.
;;; Libérer une cellule ne fait rien : elle est récupérée quand plus rien ne la désigne.

(defconstant +cellules+ 10000000 "Nombre de cellules annoncé par l'émulation.")

(defun MidiFreeSpace () "Amount of free MidiShare cells" +cellules+)
(defun MidiTotalSpace () "Total amount of cells" +cellules+)
(defun MidiGrowSpace (n) "Rend le nombre de cellules ajoutées, ici N sans rien faire." n)

;;; ------------------------------------------------------------------ événements

;;; Une cellule TMidiEv : link, date (unsigned long), evType, refNum, port, chan (des octets),
;;; puis info, 4 octets que chaque type lit à sa façon (union C, petit-boutiste sur i386) :
;;; pitch et vel aux octets 0 et 1, dur aux octets 2 et 3, deux shorts pour les
;;; paramètres 14 bits, un long pour le tempo. Les événements longs (sysex, textes) rangent
;;; leurs octets dans un vecteur extensible (EXT), à la place de la chaîne de cellules de
;;; MidiShare. Les événements privés et les tâches y rangent leurs 4 valeurs.
;;;
;;; La durée d'une note est un unsigned short dans le C de MidiShare (MidiShare.h, msEvents.c),
;;; que MidiShare, son pilote et le Player lisent sans signe (0 à 65 535). L'interface CFFI de
;;; 2013 la déclarait :short : l'accesseur Lisp dur la lit donc avec son signe (40 000 donne
;;; -25 536). Les deux lectures portent sur les mêmes 16 bits.

(deftype octet () '(unsigned-byte 8))

(defstruct (ev (:constructor %nouvel-ev (type)) (:copier %copier-ev))
  "Événement MidiShare."
  (link nil)
  (date 0)
  (type 0)
  (refnum #xff)
  (port 0)
  (chan 0)
  (info (make-array 4 :element-type 'octet :initial-element 0))
  (ext nil))

(defmethod print-object ((e ev) flux)
  (print-unreadable-object (e flux)
    (format flux "MidiEv type ~D date ~D port ~D chan ~D info ~{~D~^ ~}"
            (ev-type e) (ev-date e) (ev-port e) (ev-chan e) (coerce (ev-info e) 'list))))

(defun allocation (type)
  "Allocation d'un événement de type TYPE (tables InitNewEvMth de msEvents.c) : :petit (une
cellule), :long (cellule et données extensibles), :prive (cellule et 4 valeurs), NIL pour un
type réservé, que MidiNewEv refuse."
  (cond ((<= type typeReset) :petit)
        ((<= type typeStream) :long)
        ((<= type typeDProcess) :prive)
        ((<= type typeSeqNum) :petit)
        ((<= type typeCuePoint) :long)
        ((= type typeSpecific) :long)
        ((<= type typeApplAlarm) :petit)
        ((< type typedead) nil)
        (t :prive)))

(defun genre-champs (type)
  "Façon dont les champs d'un événement de type TYPE sont lus et écrits (tables InitSetFieldMth
et InitGetFieldMth de msEvents.c)."
  (cond ((<= type typeReset) :petit)
        ((<= type typeStream) :long)
        ((<= type typeDProcess) :prive)
        ((= type typeQFrame) :petit)
        ((<= type typeSeqNum) :p16)
        ((<= type typeCuePoint) :long)
        ((<= type typeEndTrack) :petit)
        ((= type typeTempo) :tempo)
        ((= type typeSMPTEOffset) :smpte)
        ((= type typeTimeSign) :mesure)
        ((= type typeKeySign) :tonalite)
        ((= type typeSpecific) :long)
        ((= type typePortPrefix) :petit)
        ((= type typeRcvAlarm) :indefini)
        ((= type typeApplAlarm) :tempo)
        ((< type typedead) :indefini)
        (t :prive)))

(defun MidiNewEv (typeNum)
  "Allocate a new MidiEvent"
  (let* ((type (octet typeNum))
         (genre (allocation type)))
    (when genre
      (let ((e (%nouvel-ev type)))
        (case genre
          (:long (setf (ev-ext e) (make-array 0 :element-type 'octet :adjustable t :fill-pointer 0)))
          (:prive (setf (ev-ext e) (make-array 4 :initial-element 0))))
        e))))

(defun MidiCopyEv (ev)
  "Duplicate a MidiEvent"
  (when (and ev (allocation (ev-type ev)))
    (let ((copie (%copier-ev ev))
          (ext (ev-ext ev)))
      (setf (ev-info copie) (copy-seq (ev-info ev)))
      (when ext
        (setf (ev-ext copie)
              (if (array-has-fill-pointer-p ext)
                  (make-array (length ext) :element-type 'octet :adjustable t
                                           :fill-pointer (length ext) :initial-contents ext)
                  (copy-seq ext))))
      copie)))

(defun MidiFreeEv (ev)
  "Free a MidiEvent"
  (declare (ignore ev))
  (values))

(defun MidiNewCell ()
  "Allocate a basic Cell"
  (%nouvel-ev 0))

(defun MidiFreeCell (cell)
  "Delete a basic Cell"
  (declare (ignore cell))
  (values))

;;; ------------------------------------------------------------------ champs (msEvents.c)

(defun info-16 (e i)
  "Le I-ième short de la partie info de E (octets 2I et 2I+1)."
  (let ((d (ev-info e)))
    (s16 (logior (aref d (* 2 i)) (ash (aref d (1+ (* 2 i))) 8)))))

(defun poser-info-16 (e i v)
  "Écrit V, tronqué à 16 bits, dans le I-ième short de la partie info de E."
  (let ((d (ev-info e)) (u (ldb (byte 16 0) v)))
    (setf (aref d (* 2 i)) (ldb (byte 8 0) u)
          (aref d (1+ (* 2 i))) (ldb (byte 8 8) u))))

(defun info-32 (e)
  "La partie info de E lue comme un unsigned long."
  (let ((d (ev-info e)))
    (logior (aref d 0) (ash (aref d 1) 8) (ash (aref d 2) 16) (ash (aref d 3) 24))))

(defun poser-info-32 (e v)
  "Écrit V, tronqué à 32 bits, dans la partie info de E."
  (let ((d (ev-info e)) (u (ldb (byte 32 0) v)))
    (dotimes (i 4) (setf (aref d i) (ldb (byte 8 (* 8 i)) u)))))

(defparameter +masques-smpte+ #(#x06000000 #x1F000000 #x00FC0000 #x0003F000 #x00000F80 #x0000007F)
  "smpteMask de msEvents.c.")
(defparameter +decalages-smpte+ #(29 24 18 12 7 0) "smpteShft de msEvents.c.")

(defun nombre-champs (e)
  "Nombre de champs de E (table InitCountFieldsMth de msEvents.c)."
  (let ((type (ev-type e)))
    (cond ((= type typeNote) 3)
          ((<= type typeCtrlChange) 2)
          ((<= type typeChanPress) 1)
          ((<= type typeSongPos) 2)
          ((= type typeSongSel) 1)
          ((<= type typeReset) 0)
          ((<= type typeStream) (length (ev-ext e)))
          ((<= type typeDProcess) 4)
          ((<= type typeRegParam) 2)
          ((= type typeSeqNum) 1)
          ((<= type typeCuePoint) (length (ev-ext e)))
          ((= type typeChanPrefix) 1)
          ((= type typeEndTrack) 0)
          ((= type typeTempo) 1)
          ((= type typeSMPTEOffset) 6)
          ((= type typeTimeSign) 4)
          ((= type typeKeySign) 2)
          ((= type typeSpecific) (length (ev-ext e)))
          ((= type typePortPrefix) 1)
          ((= type typeRcvAlarm) 0)
          ((= type typeApplAlarm) 1)
          ((< type typedead) 0)
          (t 4))))

(defun MidiCountFields (ev)
  "The number of fields of a MidiEvent"
  (if ev (nombre-champs ev) 0))

(defun MidiSetField (ev f v)
  "Set a field of a MidiEvent. Un index hors des champs du type est ignoré, comme dans MidiShare."
  (when ev
    (let ((d (ev-info ev)) (ext (ev-ext ev)))
      (ecase (genre-champs (ev-type ev))
        (:petit (cond ((<= 0 f 1) (setf (aref d f) (octet v)))
                      ((= f 2) (poser-info-16 ev 1 v))))
        (:p16 (when (<= 0 f 1) (poser-info-16 ev f v)))
        (:tempo (when (= f 0) (poser-info-32 ev v)))
        ;; SetFSMPTEOffset ajoute les bits par un OU, sans effacer les anciens.
        (:smpte (when (<= 0 f 5)
                  (poser-info-32 ev (logior (info-32 ev)
                                            (logand (ash v (aref +decalages-smpte+ f))
                                                    (aref +masques-smpte+ f))))))
        (:mesure (when (<= 0 f 3) (setf (aref d f) (octet v))))
        (:tonalite (when (<= 0 f 1) (setf (aref d f) (octet v))))
        (:long (when (and (<= 0 f) (< f (length ext))) (setf (aref ext f) (octet v))))
        (:prive (when (<= 0 f 3) (setf (aref ext f) v)))
        (:indefini nil))))
  (values))

(defun MidiGetField (ev f)
  "Get a field of a MidiEvent. Un index hors des champs du type rend 0, sauf pour un petit
événement, où tout index à partir de 2 rend la durée (GetFSmallEv)."
  (if (null ev)
      0
      (let ((d (ev-info ev)) (ext (ev-ext ev)))
        (ecase (genre-champs (ev-type ev))
          (:petit (if (<= 0 f 1) (aref d f) (duree-c ev)))
          (:p16 (if (<= 0 f 1) (info-16 ev f) 0))
          (:tempo (s32 (info-32 ev)))
          (:smpte (if (<= 0 f 5)
                      (ash (logand (info-32 ev) (aref +masques-smpte+ f)) (- (aref +decalages-smpte+ f)))
                      0))
          (:mesure (if (<= 0 f 3) (aref d f) 0))
          (:tonalite (if (<= 0 f 1) (aref d f) 0))
          (:long (if (and (<= 0 f) (< f (length ext))) (aref ext f) 0))
          (:prive (if (<= 0 f 3) (aref ext f) 0))
          (:indefini 0)))))

(defun MidiAddField (ev val)
  "Append a field to a MidiEvent (only for sysex and stream)"
  (when (and ev (eq (genre-champs (ev-type ev)) :long))
    (vector-push-extend (octet val) (ev-ext ev)))
  (values))

;;; ------------------------------------------------------------------ accesseurs (d'origine)

;;; Mêmes fonctions que l'interface CFFI : (date e) lit, (date e d) écrit et rend d. Comme
;;; dans l'original, les accesseurs qui écrivent avec (if v …) ne peuvent pas écrire NIL, et
;;; ceux qui lisent la structure C directement (pitch, vel, dur…) ignorent le type.

(defmacro accesseur (nom doc lecture ecriture)
  "Définit NOM, qui lit par LECTURE, ou écrit V par ECRITURE puis rend V."
  `(defun ,nom (e &optional v)
     ,doc
     (if v (progn ,ecriture v) ,lecture)))

;;; Functions common to every type of event

(defun link (e &optional (d nil d?))
  "read or set the link of an event"
  (if d? (setf (ev-link e) d) (ev-link e)))

(accesseur date "read or set the date of an event"
  (ev-date e) (setf (ev-date e) (ldb (byte 32 0) v)))
(accesseur evtype "read.set the type of an event. Be careful"
  (ev-type e) (setf (ev-type e) (octet v)))
(accesseur ref "read or set the reference number of an event"
  (ev-refnum e) (setf (ev-refnum e) (octet v)))
(accesseur port "read or set the port number of an event"
  (ev-port e) (setf (ev-port e) (octet v)))
(accesseur chan "read or set the chan number of an event"
  (ev-chan e) (setf (ev-chan e) (octet v)))

(defun field (e &optional f v)
  "give the number of fields or read/set a field of an event"
  (if f
    (if v
      (MidiSetField e f v)
      (MidiGetField e f))
    (MidiCountFields e)))

(defun fieldsList (e &optional (n 4))
  "collect all the fields of an event into a list"
  (let (l)
    (dotimes (i (min n (MidiCountFields e)))
      (push (MidiGetField e i) l))
    (nreverse l)))

;;; Specific to typeNote events

(accesseur pitch "read or set the pitch of an event"
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (octet v)))
(accesseur vel "read or set the velocity of an event"
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (octet v)))
(accesseur dur "read or set the duration of an event (lue avec son signe, comme le :short de
l'interface CFFI)"
  (info-16 e 1) (poser-info-16 e 1 v))

(defun duree-c (e)
  "La durée de la note E telle que la lit le C de MidiShare : unsigned short, 0 à 65 535."
  (ldb (byte 16 0) (info-16 e 1)))

;;; Specific to other types of events

(defun linkSE (e &optional (d nil d?))
  "read or set the link of an SEXevent (ici, le vecteur de ses octets)"
  (if d? (setf (ev-ext e) d) (ev-ext e)))

(defun linkST (e &optional (d nil d?))
  "read or set the link of an STevent (ici, le vecteur de ses 4 valeurs)"
  (if d? (setf (ev-ext e) d) (ev-ext e)))

(accesseur kpress "Pression d'une touche (octet vel)."
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (octet v)))
(accesseur ctrl "Numéro de contrôleur (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur param "Numéro de paramètre (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur num "Numéro de séquence (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur prefix "Préfixe de canal ou de port (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur tempo "Tempo, en microsecondes par noire (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur seconds "Secondes d'un décalage SMPTE (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur subframes "Sous-images d'un décalage SMPTE (champ 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(accesseur valint "Valeur (champ 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(accesseur pgm "Numéro de programme (octet pitch)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (octet v)))

(defun bend (e &optional v)
  "read or set the bend value of an event"
  (if v
    (multiple-value-bind (ms7b ls7b) (floor (+ v 8192) 128)
      (pitch e ls7b)
      (vel e ms7b))
    (- (+ (pitch e) (* 128 (vel e))) 8192)))

(defun clk (e &optional v)
  "Position d'un song position, en horloges MIDI."
  (if v
    (multiple-value-bind (ms7b ls7b) (floor (round (/ v 6)) 128)
      (pitch e ls7b)
      (vel e ms7b))
    (* 6 (+ (pitch e) (* 128 (vel e))))))

(accesseur song "Numéro de morceau (octet pitch)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (octet v)))

(defun fields (e &optional v)
  "Lit tous les champs de E, ou ajoute les champs de la liste V."
  (if v
    (let ((e e)) (mapc #'(lambda (f) (MidiAddField e f)) v))
    (let (l (e e))
      (dotimes (i (MidiCountFields e))
        (push (MidiGetField e i) l)) (nreverse l))))

(defun text (e &optional s)
  "Lit le texte de E, ou ajoute les caractères de S."
  (if s
    (fields e (map 'list #'char-code s))
    (map 'string #'code-char (fields e))))

(accesseur fmsg "Type d'un quarter frame (octet pitch)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (octet v)))
(accesseur fcount "Valeur d'un quarter frame (octet vel)."
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (octet v)))
(accesseur tsnum "Numérateur d'une mesure (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(accesseur tsdenom "Dénominateur d'une mesure (champ 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(accesseur tsclick "Horloges par clic (champ 2)." (MidiGetField e 2) (MidiSetField e 2 v))
(accesseur tsquarter "Triples croches par noire (champ 3)." (MidiGetField e 3) (MidiSetField e 3 v))
(accesseur alteration "Altérations d'une armure (champ 0)." (MidiGetField e 0) (MidiSetField e 0 v))

(defun minor-scale (e &optional v)
  "Mode mineur d'une armure (champ 1). Comme dans l'original, on ne peut pas écrire faux."
  (if v
    (MidiSetField e 1 (if v 1 0))
    (= 1 (MidiGetField e 1))))

(defun info (e &optional d)
  "read or set the info of an event"
  (if d
    (error "info: Attempt to setf an aggregate slot (midiEv.info)")
    (ev-info e)))

;;; ------------------------------------------------------------------ séquences (msSeq.c)

(defstruct (seq (:constructor MidiNewSeq ()) (:copier nil))
  "Séquence MidiShare : événements chaînés par link, du premier au dernier."
  (first nil)
  (last nil))

(defmethod print-object ((s seq) flux)
  (print-unreadable-object (s flux)
    (format flux "MidiSeq ~D événements"
            (loop for e = (seq-first s) then (ev-link e) while e count t))))

(defun firstEv (s &optional (e nil e?))
  "read or set the first event of a sequence"
  (if e? (setf (seq-first s) e) (seq-first s)))

(defun lastEv (s &optional (e nil e?))
  "read or set the last event of a sequence"
  (if e? (setf (seq-last s) e) (seq-last s)))

(defun MidiAddSeq (seq ev)
  "Add an event to a sequence : à sa date, après les événements de même date."
  (when (and seq ev)
    (let ((date (ev-date ev))
          (courant (seq-first seq)))
      (cond ((null courant)
             (setf (ev-link ev) nil
                   (seq-first seq) ev
                   (seq-last seq) ev))
            ((< date (ev-date courant))
             (setf (ev-link ev) courant
                   (seq-first seq) ev))
            ((>= date (ev-date (seq-last seq)))
             (setf (ev-link ev) nil
                   (ev-link (seq-last seq)) ev
                   (seq-last seq) ev))
            (t
             (loop while courant
                   do (when (> (ev-date (ev-link courant)) date)
                        (setf (ev-link ev) (ev-link courant)
                              (ev-link courant) ev)
                        (return))
                      (setf courant (ev-link courant)))))))
  (values))

(defun MidiClearSeq (seq)
  "Free only the content of a sequence. The sequence become empty"
  (when seq
    (setf (seq-first seq) nil (seq-last seq) nil))
  (values))

(defun MidiFreeSeq (seq)
  "Free a sequence and its content"
  (MidiClearSeq seq))

(defun MidiApplySeq (seq proc)
  "Call a function for every events of a sequence"
  (when (and seq proc)
    (let ((e (seq-first seq)))
      (loop while e
            do (let ((suivant (ev-link e)))
                 (funcall proc e)
                 (setf e suivant)))))
  (values))

;;; ------------------------------------------------------------------ horloge

(defvar *horloge* :reelle
  "Horloge de l'émulation : :REELLE (un processus suit le temps réel) ou :SIMULEE (le temps
n'avance que par avancer-jusqua).")

(defvar *origine* (get-internal-real-time)
  "Instant (en unités internes) qui sert de date 0 à l'horloge réelle.")

(defvar *temps-simule* 0 "Date courante de l'horloge simulée, en millisecondes.")

(defvar *heure-tic* nil
  "Date du tic en cours de traitement, liée dans le processus qui le traite : comme dans
MidiShare, MidiGetTime y rend la date du tic.")

(defun temps-reel ()
  "Millisecondes écoulées depuis *origine*."
  (floor (* (- (get-internal-real-time) *origine*) 1000) internal-time-units-per-second))

(defun MidiGetTime ()
  "Date courante de MidiShare, en millisecondes."
  (cond (*heure-tic*)
        ((eq *horloge* :simulee) *temps-simule*)
        (t (temps-reel))))

;;; ------------------------------------------------------------------ files d'attente

(defstruct (file (:constructor nouvelle-file ()))
  "File d'attente (premier entré, premier sorti)."
  (tete '())
  (queue '())
  (taille 0))

(defun file-mettre (f x)
  "Met X au bout de la file F."
  (let ((cellule (list x)))
    (if (file-tete f)
        (setf (cdr (file-queue f)) cellule)
        (setf (file-tete f) cellule))
    (setf (file-queue f) cellule)
    (incf (file-taille f))))

(defun file-prendre (f)
  "Retire et rend le premier élément de F, ou NIL."
  (let ((cellule (file-tete f)))
    (when cellule
      (setf (file-tete f) (cdr cellule))
      (unless (file-tete f) (setf (file-queue f) nil))
      (decf (file-taille f))
      (car cellule))))

(defun file-vider (f)
  "Vide la file F."
  (setf (file-tete f) nil (file-queue f) nil (file-taille f) 0))

;;; ------------------------------------------------------------------ applications

(defconstant +max-appls+ 128 "Nombre de numéros de référence (0 compris).")

(defstruct (appl (:constructor make-appl (name refnum)))
  "Une application MidiShare ouverte."
  name
  refnum
  (info nil)
  (filter nil)
  (rcv-alarm nil)
  (appl-alarm nil)
  (destinations '())                    ; applications connectées en sortie, la dernière en tête
  (rcv (nouvelle-file))                 ; événements reçus
  (dtasks (nouvelle-file))              ; tâches différées échues
  (active nil))                         ; a reçu pendant le tic en cours

(defvar *appls* (let ((v (make-array +max-appls+ :initial-element nil)))
                  (setf (aref v 0) (make-appl "MidiShare" 0))
                  v)
  "Applications ouvertes, par numéro de référence. Le numéro 0 est MidiShare lui-même.")

(defun appl (refnum)
  "L'application ouverte de numéro REFNUM, ou NIL (CheckRefNum)."
  (and (integerp refnum) (< -1 refnum +max-appls+) (aref *appls* refnum)))

(defun prevenir (refnum code)
  "Appelle l'alarme de contexte de chaque application qui en a une (CallAlarm, msAlarms.c)."
  (let ((argument (logior (ash refnum 16) (logand code #xffff))))
    (loop for a across *appls*
          when (and a (appl-appl-alarm a))
            do (proteger "une alarme de contexte" (appl-appl-alarm a) (appl-refnum a) argument))))

(defun MidiCountAppls ()
  "Give the number of MidiShare applications currently opened"
  (count-if-not #'null *appls*))

(defun MidiGetIndAppl (index)
  "Numéro de référence de la INDEX-ième application ouverte (de 1 à MidiCountAppls)."
  (let ((k 0))
    (dotimes (r +max-appls+ MIDIerrIndex)
      (when (aref *appls* r)
        (incf k)
        (when (= k index) (return r))))))

(defun MidiGetNamedAppl (name)
  "Give the reference number of a MidiShare application from its name"
  (or (position-if (lambda (a) (and a (string= (appl-name a) name))) *appls*)
      MIDIerrRefNu))

(defun MidiOpen (name)
  "Open a new MidiShare application, with name name. Give a unique reference number."
  (let ((r (avec-verrou
             (let ((r (position nil *appls* :start 1)))
               (when r (setf (aref *appls* r) (make-appl name r)))
               r))))
    (cond ((null r) MIDIerrSpace)
          (t (prevenir r MIDIOpenAppl) r))))

(defun MidiClose (refNum)
  "Close an opened MidiShare application from its reference number"
  (when (and (appl refNum) (> refNum 0))
    (avec-verrou
      (let ((a (aref *appls* refNum)))
        (setf (aref *appls* refNum) nil)
        (file-vider (appl-rcv a))
        (file-vider (appl-dtasks a))
        (loop for b across *appls*
              when b do (setf (appl-destinations b) (remove a (appl-destinations b))))))
    (prevenir refNum MIDICloseAppl))
  (values))

(defun MidiGetName (refNum)
  "Give the name of a MidiShare application from its reference number"
  (let ((a (appl refNum))) (and a (appl-name a))))

(defun MidiSetName (refNum name)
  "Change the name of a MidiShare application"
  (let ((a (appl refNum)))
    (when a
      (setf (appl-name a) name)
      (prevenir refNum MIDIChgName)))
  (values))

(defun MidiGetInfo (refNum)
  "Zone d'information de l'application."
  (let ((a (appl refNum))) (and a (appl-info a))))

(defun MidiSetInfo (refNum p)
  "Change la zone d'information de l'application."
  (let ((a (appl refNum))) (when a (setf (appl-info a) p)) (values)))

;;; ------------------------------------------------------------------ filtres

(defstruct (filtre (:constructor MidiNewFilter ()))
  "Filtre d'entrée : un bit par port (256), par type (256) et par canal (16), 1 si accepté.
Un filtre neuf refuse tout : midi-new-filter (2-MidiShare-Extension.lisp) accepte ensuite
explicitement ce qu'on lui demande."
  (ports (make-array 256 :element-type 'bit :initial-element 0))
  (types (make-array 256 :element-type 'bit :initial-element 0))
  (chans (make-array 16 :element-type 'bit :initial-element 0)))

(defun MidiFreeFilter (f) "Libère un filtre : rien à faire." (declare (ignore f)) (values))

(defun MidiAcceptChan (f c s) "Change the chan state of a filter"
  (setf (sbit (filtre-chans f) c) (if (vrai-p s) 1 0)) (values))
(defun MidiAcceptType (f c s) "Change the type state of a filter"
  (setf (sbit (filtre-types f) c) (if (vrai-p s) 1 0)) (values))
(defun MidiAcceptPort (f c s) "Change the port state of a filter"
  (setf (sbit (filtre-ports f) c) (if (vrai-p s) 1 0)) (values))

(defun MidiIsAcceptedChan (f c) "Returns the chan state of a filter" (sbit (filtre-chans f) c))
(defun MidiIsAcceptedType (f c) "Returns the type state of a filter" (sbit (filtre-types f) c))
(defun MidiIsAcceptedPort (f c) "Returns the port state of a filter" (sbit (filtre-ports f) c))

(defun MidiGetFilter (refNum)
  "Give a pointer to the input filter record of a MidiShare application. Give NIL if no filter is installed"
  (let ((a (appl refNum))) (and a (appl-filter a))))

(defun MidiSetFilter (refNum p)
  "Install an input filter. The argument p is a pointer to a filter record."
  (let ((a (appl refNum))) (when a (setf (appl-filter a) p)) (values)))

(defun accepte-p (filtre ev)
  "Vrai si FILTRE laisse passer EV (Propose, msHandler.c) : port et type, et canal pour les
événements de canal seulement."
  (or (null filtre)
      (let ((type (ev-type ev)))
        (and (= 1 (sbit (filtre-ports filtre) (ev-port ev)))
             (= 1 (sbit (filtre-types filtre) type))
             (or (> type typePitchWheel)
                 (= 1 (sbit (filtre-chans filtre) (logand (ev-chan ev) #x0f))))))))

;;; ------------------------------------------------------------------ alarmes

(defun MidiGetRcvAlarm (refNum) "Alarme de réception installée."
  (let ((a (appl refNum))) (and a (appl-rcv-alarm a))))
(defun MidiSetRcvAlarm (refNum alarm)
  "Install a receive alarm : une fonction de (refnum), appelée après chaque tic où
l'application a reçu des événements. NIL la retire."
  (let ((a (appl refNum))) (when a (setf (appl-rcv-alarm a) alarm)) (values)))
(defun MidiGetApplAlarm (refNum) "Alarme de contexte installée."
  (let ((a (appl refNum))) (and a (appl-appl-alarm a))))
(defun MidiSetApplAlarm (refNum alarm)
  "Installe une alarme de contexte : une fonction de (refnum code), où code vaut
(refnum de l'application concernée × 65536) + MIDIOpenAppl, MIDICloseAppl, MIDIChgName…"
  (let ((a (appl refNum))) (when a (setf (appl-appl-alarm a) alarm)) (values)))

;;; ------------------------------------------------------------------ connexions et ports

(defun MidiConnect (src dst s)
  "Connect or disconnect two MidiShare applications"
  (let ((a (appl src)) (b (appl dst)) (change nil))
    (when (and a b)
      (avec-verrou
        (cond ((and (vrai-p s) (not (member b (appl-destinations a))))
               (push b (appl-destinations a))
               (setf change t))
              ((and (not (vrai-p s)) (member b (appl-destinations a)))
               (setf (appl-destinations a) (remove b (appl-destinations a)))
               (setf change t))))
      (when change (prevenir src MIDIChgConnect))))
  (values))

(defun MidiIsConnected (src dst)
  "Test if two MidiShare applications are connected"
  (let ((a (appl src)) (b (appl dst)))
    (booleen (and a b (member b (appl-destinations a))))))

(defvar *etat-ports* (make-array 256 :element-type 'bit :initial-element 1)
  "État (ouvert 1, fermé 0) des 256 ports de MidiShare.")

(defun MidiGetPortState (port) "État d'un port." (sbit *etat-ports* port))
(defun MidiSetPortState (port state) "Ouvre ou ferme un port."
  (setf (sbit *etat-ports* port) (if (vrai-p state) 1 0)) (values))

;;; ------------------------------------------------------------------ ordonnanceur

;;; Les événements à distribuer attendent dans un tas, rangés par (date, rang, ordre) : un
;;; événement planifié à une date déjà passée part au tic suivant avec le rang 0, avant ceux
;;; de rang 1 déjà prévus pour ce tic (file « late » de msSorter.c) ; à date et rang égaux,
;;; l'ordre d'envoi est gardé.

(defstruct (echeance (:constructor echeance (date rang ordre ev)))
  "Un événement en attente de distribution."
  date rang ordre ev)

(defun avant-p (a b)
  "Vrai si l'échéance A passe avant B."
  (or (< (echeance-date a) (echeance-date b))
      (and (= (echeance-date a) (echeance-date b))
           (or (< (echeance-rang a) (echeance-rang b))
               (and (= (echeance-rang a) (echeance-rang b))
                    (< (echeance-ordre a) (echeance-ordre b)))))))

(defvar *tas* (make-array 256 :adjustable t :fill-pointer 0) "Échéances en attente (tas binaire).")
(defvar *ordre* 0 "Compteur d'envoi, pour garder l'ordre à date égale.")

(defun tas-ajouter (x)
  "Ajoute l'échéance X au tas."
  (vector-push-extend x *tas*)
  (let ((i (1- (fill-pointer *tas*))))
    (loop while (> i 0)
          do (let ((p (floor (1- i) 2)))
               (if (avant-p (aref *tas* i) (aref *tas* p))
                   (progn (rotatef (aref *tas* i) (aref *tas* p)) (setf i p))
                   (return))))))

(defun tas-retirer ()
  "Retire et rend la première échéance du tas."
  (let* ((premier (aref *tas* 0))
         (dernier (vector-pop *tas*))
         (n (fill-pointer *tas*)))
    (when (> n 0)
      (setf (aref *tas* 0) dernier)
      (let ((i 0))
        (loop
          (let* ((g (1+ (* 2 i))) (d (1+ g)) (m i))
            (when (and (< g n) (avant-p (aref *tas* g) (aref *tas* m))) (setf m g))
            (when (and (< d n) (avant-p (aref *tas* d) (aref *tas* m))) (setf m d))
            (when (= m i) (return))
            (rotatef (aref *tas* i) (aref *tas* m))
            (setf i m)))))
    premier))

(defun prochaine-date ()
  "Date de la première échéance, ou NIL si rien n'attend."
  (and (plusp (fill-pointer *tas*)) (echeance-date (aref *tas* 0))))

(defun planifier (ev)
  "Confie EV à l'ordonnanceur (fifoput dans la liste du trieur)."
  (avec-verrou
    (let ((maintenant (MidiGetTime))
          (d (ev-date ev)))
      (if (> d maintenant)
          (tas-ajouter (echeance d 1 (incf *ordre*) ev))
          (tas-ajouter (echeance (1+ maintenant) 0 (incf *ordre*) ev))))
    (assurer-horloge)
    (reveiller)))

(defvar *actives* '() "Applications qui ont reçu pendant le tic en cours, la dernière en tête.")

(defun recevoir (a ev)
  "Dépose EV dans la file de réception de A (RawAccept)."
  (setf (ev-link ev) nil)
  (file-mettre (appl-rcv a) ev)
  (unless (appl-active a)
    (setf (appl-active a) t)
    (push a *actives*)))

(defun proposer (a ev)
  "Propose une copie de EV à l'application A, si son filtre l'accepte (Propose et Accept)."
  (when (accepte-p (appl-filter a) ev)
    (let ((copie (MidiCopyEv ev)))
      (when copie
        (if (= (appl-refnum a) 0)
            (sortie-pilote copie)
            (recevoir a copie))))))

(defun distribuer (ev)
  "Distribue un événement échu (DispatchEvents, msHandler.c)."
  (let ((type (ev-type ev)))
    (unless (>= type typeReserved)
      (let* ((r (logand (ev-refnum ev) #x7f))
             (a (appl r)))
        (when a
          (cond ((or (>= type typeQFrame) (< type typePrivate))
                 (if (logbitp 7 (ev-refnum ev))
                     (progn (setf (ev-refnum ev) r)
                            (if (= r 0) (sortie-pilote ev) (recevoir a ev)))
                     (dolist (b (appl-destinations a)) (proposer b ev))))
                ((= type typeProcess)
                 (let ((x (ev-ext ev)))
                   (proteger "une tâche" (aref x 0) (ev-date ev) (ev-refnum ev)
                             (aref x 1) (aref x 2) (aref x 3))))
                ((= type typeDProcess)
                 (file-mettre (appl-dtasks a) ev))
                (t (recevoir a ev))))))))

(defun alarmes-de-reception ()
  "Appelle l'alarme de réception de chaque application qui a reçu (RcvAlarmLoop)."
  (let ((actives (reverse *actives*)))
    (setf *actives* '())
    (dolist (a actives)
      (setf (appl-active a) nil)
      (let ((alarme (appl-rcv-alarm a)))
        (when (and alarme (eq a (appl (appl-refnum a))))
          (proteger "une alarme de réception" alarme (appl-refnum a)))))))

(defun traiter-jusqua (limite)
  "Traite, tic par tic, toutes les échéances jusqu'à la date LIMITE comprise (verrou tenu)."
  (loop for tic = (prochaine-date)
        while (and tic (<= tic limite))
        do (let ((prets '()))
             (loop while (eql (prochaine-date) tic)
                   do (push (echeance-ev (tas-retirer)) prets))
             (let ((*heure-tic* tic))
               (when (eq *horloge* :simulee) (setf *temps-simule* tic))
               (dolist (ev (nreverse prets)) (distribuer ev))
               (alarmes-de-reception)))))

;;; Horloge réelle : un processus attend la prochaine échéance, sous le verrou qu'il ne
;;; relâche qu'en attendant. Il attend un peu moins que nécessaire, puis par pas de 0,2 ms.

(defvar *fil-horloge* nil "Processus de l'horloge réelle, s'il tourne.")
(defvar *arret-horloge* nil "Vrai pour demander l'arrêt du processus de l'horloge.")

(defun boucle-horloge ()
  "Corps du processus de l'horloge réelle."
  (avec-verrou
    (loop until *arret-horloge*
          do (let ((prochaine (prochaine-date)))
               (if (null prochaine)
                   (attendre nil)
                   (let ((retard (- prochaine (temps-reel))))
                     (cond ((> retard 2) (attendre (/ (- retard 1) 1000.0)))
                           ((> retard 0) (attendre 0.0002))
                           (t (traiter-jusqua (temps-reel))))))))
    (setf *fil-horloge* nil)))

(defun assurer-horloge ()
  "Lance le processus de l'horloge réelle s'il ne tourne pas (verrou tenu)."
  (when (and (eq *horloge* :reelle) (null *fil-horloge*))
    (setf *arret-horloge* nil
          *fil-horloge* (lancer-fil "horloge MidiShare" #'boucle-horloge))))

(defun arreter-horloge ()
  "Arrête le processus de l'horloge réelle, s'il tourne, et attend sa fin."
  (let ((fil (avec-verrou
               (setf *arret-horloge* t)
               (reveiller)
               *fil-horloge*)))
    (when fil (attendre-fin-fil fil))
    (setf *fil-horloge* nil *arret-horloge* nil)
    (values)))

(defun horloge-simulee (&optional (debut 0))
  "Passe à l'horloge simulée, à la date DEBUT (en ms). Les échéances en attente sont gardées."
  (arreter-horloge)
  (avec-verrou
    (setf *horloge* :simulee
          *temps-simule* debut))
  (values))

(defun horloge-reelle ()
  "Revient à l'horloge réelle, qui reprend à la date courante de l'horloge simulée."
  (avec-verrou
    (when (eq *horloge* :simulee)
      (setf *origine* (- (get-internal-real-time)
                         (floor (* *temps-simule* internal-time-units-per-second) 1000))))
    (setf *horloge* :reelle)
    (when (prochaine-date) (assurer-horloge) (reveiller)))
  (values))

(defun avancer-jusqua (date)
  "Horloge simulée : traite tous les tics jusqu'à DATE comprise, puis y fixe la date courante."
  (unless (eq *horloge* :simulee)
    (error "avancer-jusqua : l'horloge n'est pas simulée."))
  (avec-verrou
    (traiter-jusqua date)
    (setf *temps-simule* (max *temps-simule* date)))
  (values))

(defun avancer (ms)
  "Horloge simulée : avance de MS millisecondes."
  (avancer-jusqua (+ (MidiGetTime) ms)))

(defun reinitialiser ()
  "Remet l'émulation à neuf (pour les essais) : horloge réelle arrêtée, échéances oubliées,
applications fermées, connexions de MidiShare effacées."
  (arreter-horloge)
  (avec-verrou
    (setf (fill-pointer *tas*) 0
          *actives* '())
    (loop for r from 1 below +max-appls+ do (setf (aref *appls* r) nil))
    (let ((ms (aref *appls* 0)))
      (setf (appl-destinations ms) '())
      (file-vider (appl-rcv ms))
      (file-vider (appl-dtasks ms))))
  (values))

;;; ------------------------------------------------------------------ envoi (msXmtRcv.c)

(defun MidiSendIm (refNum ev)
  "send an event now"
  (when ev
    (setf (ev-refnum ev) (octet refNum)
          (ev-date ev) (ldb (byte 32 0) (MidiGetTime)))
    (planifier ev))
  (values))

(defun MidiSend (refNum ev)
  "send an event using its own date"
  (when ev
    (setf (ev-refnum ev) (octet refNum))
    (planifier ev))
  (values))

(defun MidiSendAt (refNum ev date)
  "send an event at date <date>"
  (when ev
    (setf (ev-refnum ev) (octet refNum)
          (ev-date ev) (ldb (byte 32 0) date))
    (planifier ev))
  (values))

;;; ------------------------------------------------------------------ réception

(defun MidiCountEvs (refNum)
  "Give the number of events waiting in the reception fifo"
  (let ((a (appl refNum)))
    (if a (avec-verrou (file-taille (appl-rcv a))) 0)))

(defun MidiGetEv (refNum)
  "Read an event from the reception fifo"
  (let ((a (appl refNum)))
    (and a (avec-verrou (file-prendre (appl-rcv a))))))

(defun MidiAvailEv (refNum)
  "Get a pointer to the first event in the fifo without removing it"
  (let ((a (appl refNum)))
    (and a (avec-verrou (car (file-tete (appl-rcv a)))))))

(defun MidiFlushEvs (refNum)
  "Delete all the events waiting in the fifo"
  (let ((a (appl refNum)))
    (when a (avec-verrou (file-vider (appl-rcv a)))))
  (values))

;;; ------------------------------------------------------------------ données partagées (msMail.c)

;;; Une adresse mémoire devient une cellule : son CAR tient la valeur.

(defun MidiReadSync (adrMem)
  "Read and clear a memory address (not-interruptible)"
  (avec-verrou (prog1 (car adrMem) (setf (car adrMem) nil))))

(defun MidiWriteSync (adrMem val)
  "Écrit VAL à l'adresse et rend l'ancien contenu (msMail.c)."
  (avec-verrou (prog1 (car adrMem) (setf (car adrMem) val))))

;;; ------------------------------------------------------------------ tâches (msTasks.c)

;;; Une tâche est une fonction Lisp de (date refnum a1 a2 a3). Celles de MidiTask et MidiCall
;;; sont appelées par l'horloge à leur date. Celles de MidiDTask sont déposées à leur date
;;; dans la file de l'application, qui les exécute par MidiExec1DTask.

(defun nouvelle-tache (type proc date refnum a1 a2 a3)
  "Crée et planifie l'événement d'une tâche (MSTask, MSDTask)."
  (let* ((e (MidiNewEv type))
         (x (ev-ext e)))
    (setf (ev-date e) (ldb (byte 32 0) date)
          (ev-refnum e) (octet refnum)
          (aref x 0) proc (aref x 1) a1 (aref x 2) a2 (aref x 3) a3)
    (planifier e)
    e))

(defun MidiCall (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>"
  (nouvelle-tache typeProcess proc date refNum arg1 arg2 arg3)
  (values))

(defun MidiTask (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>. Return a pointer to the corresponding typeProcess event"
  (nouvelle-tache typeProcess proc date refNum arg1 arg2 arg3))

(defun MidiDTask (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>. Return a pointer to the corresponding typeDProcess event"
  (nouvelle-tache typeDProcess proc date refNum arg1 arg2 arg3))

(defun MidiForgetTask (ev)
  "Forget a previously scheduled typeProcess or typeDProcess event created by MidiTask or MidiDTask.
L'événement devient typeDead : l'horloge l'ignorera. Une tâche différée déjà déposée dans la file
de l'application reste exécutée par MidiExec1DTask, comme dans MidiShare (ForgetTaskSync)."
  (avec-verrou
    (when (and ev (member (ev-type ev) (list typeProcess typeDProcess)))
      (setf (ev-type ev) typedead)))
  (values))

(defun MidiForgetTaskHdl (thdl)
  "Comme MidiForgetTask, à partir d'une cellule dont le CAR désigne la tâche (pointeur sur
pointeur en C), que l'on remet à NIL."
  (avec-verrou
    (when (consp thdl)
      (MidiForgetTask (car thdl))
      (setf (car thdl) nil)))
  (values))

(defun MidiCountDTasks (refNum)
  "Give the number of typeDProcess events waiting"
  (let ((a (appl refNum)))
    (if a (avec-verrou (file-taille (appl-dtasks a))) 0)))

(defun MidiFlushDTasks (refNum)
  "Remove all the typeDProcess events waiting"
  (let ((a (appl refNum)))
    (when a (avec-verrou (file-vider (appl-dtasks a)))))
  (values))

(defun MidiExec1DTask (refNum)
  "Call the next typeDProcess waiting : dans le processus appelant, sans protection, comme en C."
  (let* ((a (appl refNum))
         (ev (and a (avec-verrou (file-prendre (appl-dtasks a))))))
    (when ev
      (let ((x (ev-ext ev)))
        (funcall (aref x 0) (ev-date ev) (ev-refnum ev) (aref x 1) (aref x 2) (aref x 3)))))
  (values))

;;; ------------------------------------------------------------------ pilote de sortie

;;; Ce que reçoit MidiShare (numéro 0) est traduit en octets MIDI comme le faisait le pilote
;;; CoreMIDI de MidiShare (lib/EventToMidiStream.c, msMidiInOut.c) : un message complet par
;;; appel, avec son octet d'état (le statut courant du pilote n'est pas repris : CoreMIDI veut
;;; des messages complets). Les octets de données ne sont pas masqués à 7 bits, comme en C.

(defvar *sortie* nil
  "Pilote de sortie : NIL (rien ne sort) ou une fonction de (date port octets), appelée par
l'horloge pour chaque message MIDI. DATE est le tic en cours, en ms ; OCTETS un vecteur.
On la pose par setf : une liaison par let ne vaut que dans le processus qui la fait, pas
dans celui de l'horloge réelle.")

(defun emettre (port &rest octets)
  "Remet un message MIDI au pilote."
  (when *sortie*
    (proteger "le pilote de sortie" *sortie* (MidiGetTime) port
              (coerce (mapcar #'octet octets) '(vector octet)))))

(defun tache-note-off (date refnum ev a2 a3)
  "Tâche du pilote qui envoie la fin d'une note (KOffTask)."
  (declare (ignore date refnum a2 a3))
  (sortie-pilote ev))

(defun sortie-pilote (ev)
  "Traduit EV en octets MIDI pour le pilote (MidiStreamPutEvent). Une note part en key-on ;
la même cellule devient un key-on de vélocité nulle, daté de date + dur, qu'une tâche envoie."
  (let* ((type (ev-type ev))
         (c (ev-chan ev))
         (p (ev-port ev))
         (d (ev-info ev))
         (d0 (aref d 0))
         (d1 (aref d 1)))
    (cond
      ((= type typeNote)
       (emettre p (+ #x90 c) d0 d1)
       (setf (ev-type ev) typeKeyOn
             (aref d 1) 0
             (ev-date ev) (ldb (byte 32 0) (+ (ev-date ev) (duree-c ev))))
       (MidiTask #'tache-note-off (ev-date ev) 0 ev nil nil))
      ((= type typeKeyOn) (emettre p (+ #x90 c) d0 d1))
      ((= type typeKeyOff) (emettre p (+ #x80 c) d0 d1))
      ((= type typeKeyPress) (emettre p (+ #xA0 c) d0 d1))
      ((= type typeCtrlChange) (emettre p (+ #xB0 c) d0 d1))
      ((= type typeProgChange) (emettre p (+ #xC0 c) d0))
      ((= type typeChanPress) (emettre p (+ #xD0 c) d0))
      ((= type typePitchWheel) (emettre p (+ #xE0 c) d0 d1))
      ((= type typeSongPos) (emettre p #xF2 d0 d1))
      ((= type typeSongSel) (emettre p #xF3 d0))
      ((= type typeClock) (emettre p #xF8))
      ((= type typeStart) (emettre p #xFA))
      ((= type typeContinue) (emettre p #xFB))
      ((= type typeStop) (emettre p #xFC))
      ((= type typeTune) (emettre p #xF6))
      ((= type typeActiveSens) (emettre p #xFE))
      ((= type typeReset) (emettre p #xFF))
      ((= type typeSysEx) (apply #'emettre p #xF0 (append (coerce (ev-ext ev) 'list) (list #xF7))))
      ((= type typeStream) (when (plusp (length (ev-ext ev)))
                             (apply #'emettre p (coerce (ev-ext ev) 'list))))
      ((= type typeQFrame) (emettre p #xF1 (+ (ash d0 4) d1)))
      ((= type typeCtrl14b)
       (let ((n (logand (info-16 ev 0) #x1F)) (v (logand (info-16 ev 1) #x3FFF)))
         (emettre p (+ #xB0 c) n (ash v -7))
         (emettre p (+ #xB0 c) (+ n 32) (logand v #x7F))))
      ((or (= type typeNonRegParam) (= type typeRegParam))
       (let ((n (logand (info-16 ev 0) #x3FFF)) (v (logand (info-16 ev 1) #x3FFF))
             (msb (if (= type typeNonRegParam) 99 101)))
         (emettre p (+ #xB0 c) msb (ash n -7))
         (emettre p (+ #xB0 c) (1- msb) (logand n #x7F))
         (emettre p (+ #xB0 c) 6 (ash v -7))
         (emettre p (+ #xB0 c) 38 (logand v #x7F))))
      ;; Les autres types (fichiers MIDI, privés…) ne sortent pas (NullLinearizeMth).
      (t nil))))

;;; ------------------------------------------------------------------ réception par alarme (d'origine)

(defvar *midishare-recv* nil)

(defun midishare-callback (refnum)
  "Alarme de réception de midishare-receive : passe chaque événement reçu à *midishare-recv*."
  (restart-case
      (handler-bind ((error
                      #'(lambda (c)
                          (declare (ignore c))
                          (invoke-restart 'callback-error-exit))))
        (do ((ev (MidiGetEv refnum)
                 (MidiGetEv refnum)))
            ((or (not *midishare-recv*)
                 (null ev))
             (values))
          (funcall *midishare-recv* ev)))
    (callback-error-exit ()
      (format
       t "~&Caught error under Midishare callback, aborting receive!~%")
      (MidiFlushEvs refnum)
      (MidiSetRcvAlarm refnum nil)
      (values))))

(defun midishare-receive-stop (refnum)
  "Arrête la réception par midishare-receive."
  (unless *midishare-recv*
    (error "midishare-receive-stop: not receiving."))
  (MidiSetRcvAlarm refnum nil)
  (MidiFlushEvs refnum)
  (setq *midishare-recv* nil)
  (values))

(defun midishare-stop-receive (refnum)
  "Nom exporté par l'interface d'origine pour midishare-receive-stop, qu'elle ne définissait pas."
  (midishare-receive-stop refnum))

(defun midishare-receive (refnum hook)
  "Passe à HOOK chaque événement reçu par l'application REFNUM."
  (when *midishare-recv*
    (error "midishare-receive: already receiving."))
  (setq *midishare-recv* hook)
  (MidiSetRcvAlarm refnum #'midishare-callback)
  (values))

;;; ------------------------------------------------------------------ démarrage et fin (d'origine)

;;;-----------------------------------------------------------------------
;;; 			 To Add Startup and Quit Actions
;;;-----------------------------------------------------------------------

(unless (and (boundp '*lisp-startup-functions*)
             (boundp '*lisp-cleanup-functions*))
  (defvar *lisp-startup-functions* nil)
  (defvar *lisp-cleanup-functions* nil))

;;;..................................................: add-startup-action
(defun add-startup-action (fun)
  (pushnew fun *lisp-startup-functions*))

;;;..................................................: add-quit-action
(defun add-quit-action (fun)
  (pushnew fun *lisp-cleanup-functions*))

(eval-when (:load-toplevel :execute)
  (pushnew :midishare *features*))

;;; ------------------------------------------------------------------ bouchons

;;; Synchronisation, SMPTE, pilotes et slots : seulement référencés par CLCE, jamais appelés.
(a-emuler "synchronisation et slots, hors du plan : CLCE ne les appelle pas"
  MidiGetSyncInfo MidiSetSyncMode MidiGetExtTime MidiInt2ExtTime MidiExt2IntTime
  MidiTime2Smpte MidiSmpte2Time MidiCountDrivers MidiGetIndDriver MidiGetDriverInfos
  MidiGetIndSlot MidiGetSlotInfos MidiConnectSlot MidiIsSlotConnected
  MidiNewSmpteLocation MidiFreeSmpteLocation MidiNewSyncInfo MidiFreeSyncInfo)
