;;;; -*- coding: utf-8 -*-
;;;; Émulation de MidiShare en Lisp : remplace 1-MidiShare/0-MidiShare-CFFI.lisp.
;;;;
;;;; Mêmes noms et mêmes conventions que l'interface CFFI d'origine : un booléen passé à
;;;; MidiShare vaut -1 ou 0 (un char C), un booléen rendu est un entier où 0 vaut faux, un
;;;; numéro de référence d'application est un entier, à partir de 1 pour les applications
;;;; (0 désigne MidiShare lui-même, c'est-à-dire les ports physiques). Le pointeur nul devient
;;;; NIL.
;;;;
;;;; État à l'étape 1 du plan (analyse-clce-lisp-sans-natif.md) : ce que le chargement de CLCE
;;;; exécute fonctionne réellement (applications, filtres, connexions, actions de démarrage et
;;;; de fin, horloge). Le reste est en bouchon : un appel signale une erreur qui nomme la
;;;; fonction et l'étape du plan qui l'écrira.

(in-package :midishare)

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

(defun vrai-p (s)
  "Un booléen passé à MidiShare : -1, 1 ou T sont vrais, 0 et NIL faux."
  (not (or (null s) (eql s 0))))

(defun booleen (x)
  "Un booléen rendu par MidiShare : 1 ou 0."
  (if x 1 0))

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

(defconstant +cellules+ 10000000 "Nombre de cellules annoncé par l'émulation.")

(defun MidiFreeSpace () "Amount of free MidiShare cells" +cellules+)
(defun MidiTotalSpace () "Total amount of cells" +cellules+)
(defun MidiGrowSpace (n) "Rend le nombre de cellules ajoutées, ici N sans rien faire." n)

;;; ------------------------------------------------------------------ horloge

(defvar *origine* (get-internal-real-time)
  "Instant (en unités internes) qui sert de date 0 à MidiGetTime.")

(defun MidiGetTime ()
  "Date courante de MidiShare, en millisecondes."
  (floor (* (- (get-internal-real-time) *origine*) 1000) internal-time-units-per-second))

;;; ------------------------------------------------------------------ applications

(defconstant +max-appls+ 128 "Nombre de numéros de référence (0 compris).")

(defstruct (appl (:constructor make-appl (name)))
  "Une application MidiShare ouverte."
  name
  (info nil)
  (filter nil)
  (rcv-alarm nil)
  (appl-alarm nil)
  (destinations '()))                   ; numéros des applications connectées en sortie

(defvar *appls* (let ((v (make-array +max-appls+ :initial-element nil)))
                  (setf (aref v 0) (make-appl "MidiShare"))
                  v)
  "Applications ouvertes, par numéro de référence. Le numéro 0 est MidiShare lui-même.")

(defun appl (refnum)
  "L'application ouverte de numéro REFNUM, ou NIL."
  (and (integerp refnum) (< -1 refnum +max-appls+) (aref *appls* refnum)))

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
  (avec-verrou
    (let ((r (position nil *appls* :start 1)))
      (cond ((null r) MIDIerrSpace)
            (t (setf (aref *appls* r) (make-appl name)) r)))))

(defun MidiClose (refNum)
  "Close an opened MidiShare application from its reference number"
  (avec-verrou
    (when (and (appl refNum) (> refNum 0))
      (setf (aref *appls* refNum) nil)
      (loop for a across *appls*
            when a do (setf (appl-destinations a) (remove refNum (appl-destinations a)))))
    (values)))

(defun MidiGetName (refNum)
  "Give the name of a MidiShare application from its reference number"
  (let ((a (appl refNum))) (and a (appl-name a))))

(defun MidiSetName (refNum name)
  "Change the name of a MidiShare application"
  (let ((a (appl refNum))) (when a (setf (appl-name a) name)) (values)))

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

;;; ------------------------------------------------------------------ alarmes

(defun MidiGetRcvAlarm (refNum) "Alarme de réception installée."
  (let ((a (appl refNum))) (and a (appl-rcv-alarm a))))
(defun MidiSetRcvAlarm (refNum alarm) "Install a receive alarm"
  (let ((a (appl refNum))) (when a (setf (appl-rcv-alarm a) alarm)) (values)))
(defun MidiGetApplAlarm (refNum) "Alarme de contexte installée."
  (let ((a (appl refNum))) (and a (appl-appl-alarm a))))
(defun MidiSetApplAlarm (refNum alarm) "Installe une alarme de contexte."
  (let ((a (appl refNum))) (when a (setf (appl-appl-alarm a) alarm)) (values)))

;;; ------------------------------------------------------------------ connexions et ports

(defun MidiConnect (src dst s)
  "Connect or disconnect two MidiShare applications"
  (avec-verrou
    (let ((a (appl src)))
      (when (and a (appl dst))
        (if (vrai-p s)
            (pushnew dst (appl-destinations a))
            (setf (appl-destinations a) (remove dst (appl-destinations a))))))
    (values)))

(defun MidiIsConnected (src dst)
  "Test if two MidiShare applications are connected"
  (let ((a (appl src))) (booleen (and a (member dst (appl-destinations a))))))

(defvar *etat-ports* (make-array 256 :element-type 'bit :initial-element 1)
  "État (ouvert 1, fermé 0) des 256 ports de MidiShare.")

(defun MidiGetPortState (port) "État d'un port." (sbit *etat-ports* port))
(defun MidiSetPortState (port state) "Ouvre ou ferme un port."
  (setf (sbit *etat-ports* port) (if (vrai-p state) 1 0)) (values))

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

;;; ------------------------------------------------------------------ bouchons (étape 2)

;;; Événements et leurs champs.
(a-emuler "étape 2 du plan"
  link date evtype ref port chan field fieldsList pitch vel dur linkSE linkST kpress ctrl
  param num prefix tempo seconds subframes valint pgm bend clk song fields text fmsg fcount
  tsnum tsdenom tsclick tsquarter alteration minor-scale info
  MidiNewEv MidiCopyEv MidiFreeEv MidiSetField MidiGetField MidiAddField MidiCountFields
  MidiNewCell MidiFreeCell)

;;; Séquences.
(a-emuler "étape 2 du plan"
  firstEv lastEv MidiNewSeq MidiAddSeq MidiFreeSeq MidiClearSeq MidiApplySeq)

;;; Envoi, réception, tâches.
(a-emuler "étape 2 du plan"
  MidiSendIm MidiSend MidiSendAt MidiCountEvs MidiGetEv MidiAvailEv MidiFlushEvs
  MidiReadSync MidiWriteSync
  MidiCall MidiTask MidiDTask MidiForgetTaskHdl MidiForgetTask MidiCountDTasks
  MidiFlushDTasks MidiExec1DTask
  midishare-receive midishare-stop-receive)

;;; Synchronisation, SMPTE, pilotes et slots : seulement référencés par CLCE, jamais appelés.
(a-emuler "étape 2 du plan"
  MidiGetSyncInfo MidiSetSyncMode MidiGetExtTime MidiInt2ExtTime MidiExt2IntTime
  MidiTime2Smpte MidiSmpte2Time MidiCountDrivers MidiGetIndDriver MidiGetDriverInfos
  MidiGetIndSlot MidiGetSlotInfos MidiConnectSlot MidiIsSlotConnected
  MidiNewSmpteLocation MidiFreeSmpteLocation MidiNewSyncInfo MidiFreeSyncInfo)
