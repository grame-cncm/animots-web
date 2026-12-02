;;;; -*- coding: utf-8 -*-
;;;; MidiShare emulated in Lisp: replaces 1-MidiShare/0-MidiShare-CFFI.lisp.
;;;;
;;;; Same names and same conventions as the original CFFI interface: a boolean passed to
;;;; MidiShare is -1 or 0 (a C char), a boolean returned is an integer where 0 means false, an
;;;; application reference number is an integer, from 1 for the applications (0 stands for
;;;; MidiShare itself, that is, the physical ports). The null pointer becomes NIL.
;;;;
;;;; Reference: the C source of MidiShare (GRAME, MPL 2.0 license), not its documentation.
;;;; Each function cites the C file it follows (src/common/Memory/msEvents.c, msSeq.c,
;;;; Kernel/msHandler.c, Sorter/msSorter.c, Clients/msTasks.c, msXmtRcv.c, msConnx.c,
;;;; msMail.c, and the macOS driver msMidiInOut.c with lib/EventToMidiStream.c). The event
;;;; layout is the one of MidiShare in 2013 on i386, as declared by the CFFI interface: a
;;;; 16-byte cell whose info part is 4 bytes long, with a note duration on 16 bits (short),
;;;; read as signed.
;;;;
;;;; Time. MidiShare advances by one tick per millisecond. The emulation is only woken up at
;;;; the dates where there is something to do, but it handles each date as a MidiShare tick:
;;;; the ready events are dispatched there in the sorter's order (a late event goes out at the
;;;; next tick, before those already due at that tick; at equal dates, in sending order), then
;;;; the receive alarms are called. Two clocks:
;;;;  - real (default): a "horloge MidiShare" thread waits for the next date;
;;;;  - simulated: nothing moves until advance-to is called, which processes every tick up to
;;;;    the requested date in the calling thread (tests, accelerated endurance).
;;;;
;;;; Output. What MidiShare itself (number 0) receives goes to the driver, as MidiShare's
;;;; CoreMIDI driver did: each event is translated into MIDI bytes, and a note goes out as a
;;;; key-on, then as a key-on with zero velocity after its duration. The bytes are handed to
;;;; the function *output*; without it, nothing goes out. The CoreMIDI driver of step 5 of the
;;;; plan will plug in there.
;;;;
;;;; What remains stubbed: synchronisation and SMPTE, drivers and "slots" of MidiShare 1.9.
;;;; CLCE only references them.

(in-package :midishare)

(declaim (ftype function ensure-clock driver-output c-duration))

;;; ------------------------------------------------------------------ emulation tools

(defmacro to-emulate (reason &rest names)
  "Defines each function of NAMES as a stub that signals it remains to be written, and why
(REASON, for example \"étape 2 du plan\")."
  `(progn
     ,@(loop for name in names
             collect `(defun ,name (&rest args)
                        (declare (ignore args))
                        (error "Émulation : ~S n'est pas encore écrit (~A)." ',name ,reason)))))

(defvar *lock*
  #+lispworks (mp:make-lock :name "MidiShare émulé")
  #+sbcl (sb-thread:make-mutex :name "MidiShare émulé")
  "Lock of the emulation. It replaces the interrupt masking of 2013: the scheduler of the
emulation is a separate thread, which has to be excluded, not an interrupt.")

(defmacro with-lock-held (&body body)
  "Runs BODY while holding the emulation lock, which the same thread may take again."
  #+lispworks `(mp:with-lock (*lock*) ,@body)
  #+sbcl `(sb-thread:with-recursive-lock (*lock*) ,@body)
  #-(or lispworks sbcl) `(progn ,@body))

(defvar *signal*
  #+lispworks (mp:make-condition-variable :name "horloge MidiShare")
  #+sbcl (sb-thread:make-waitqueue :name "horloge MidiShare")
  "Wakes up the clock thread when a closer date is scheduled.")

(defun wait-signal (seconds)
  "Releases the lock (held only once) and waits for a wake-up, or SECONDS (NIL: no limit)."
  #+lispworks (mp:condition-variable-wait *signal* *lock* :timeout seconds)
  ;; SBCL returns NIL without taking the lock back when the timeout expires: take it back then.
  #+sbcl (unless (sb-thread:condition-wait *signal* *lock* :timeout seconds)
           (unless (sb-thread:holding-mutex-p *lock*)
             (sb-thread:grab-mutex *lock*)))
  #-(or lispworks sbcl) (declare (ignore seconds)))

(defun wake-clock ()
  "Wakes up the clock thread (called while holding the lock)."
  #+lispworks (mp:condition-variable-signal *signal*)
  #+sbcl (sb-thread:condition-notify *signal*))

(defun start-thread (name function)
  "Runs FUNCTION in a new thread named NAME."
  #+lispworks (mp:process-run-function name '() function)
  #+sbcl (sb-thread:make-thread function :name name)
  #-(or lispworks sbcl) (error "Pas de processus dans cette implémentation (~A)." name))

(defun join-thread (thread)
  "Waits for the end of THREAD."
  #+lispworks (loop while (mp:process-alive-p thread) do (sleep 0.005))
  #+sbcl (sb-thread:join-thread thread :default nil)
  #-(or lispworks sbcl) thread)

(defun true-p (s)
  "A boolean passed to MidiShare: -1, 1 or T are true, 0 and NIL false."
  (not (or (null s) (eql s 0))))

(defun c-boolean (x)
  "A boolean returned by MidiShare: 1 or 0."
  (if x 1 0))

(defun byte8 (v)
  "V truncated to one byte, like a C assignment to a Byte field. V must be an integer."
  (ldb (byte 8 0) v))

(defun s16 (u)
  "The 16-bit unsigned integer U read as a C short."
  (if (>= u #x8000) (- u #x10000) u))

(defun s32 (u)
  "The 32-bit unsigned integer U read as an i386 C long."
  (if (>= u #x80000000) (- u #x100000000) u))

(defvar *log* *error-output*
  "Stream for the emulation's messages (errors caught in the clock).")

(defvar *errors* 0
  "Number of errors caught in a task, an alarm or the driver since loading.")

(defun guarded-call (context function &rest args)
  "Calls FUNCTION on ARGS. An error is caught, counted and reported (\"ATTENTION\") instead of
stopping the clock: in 2013, a Lisp error in a C callback was caught in the same way
(midishare-callback)."
  (handler-case (apply function args)
    (error (c)
      (incf *errors*)
      (ignore-errors
       (format *log* "~&;; ATTENTION MidiShare émulé : erreur dans ~A : ~A~%" context c)
       (force-output *log*))
      nil)))

;;; ------------------------------------------------------------------ constants (original)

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

;;; ------------------------------------------------------------------ MidiShare present

(defvar *midishare* nil "True once MidiShare is \"loaded\" (midishare-framework).")

(defun midishare-framework ()
  "Stood for loading the MidiShare library: there is nothing left to load."
  (setq *midishare* t))

(defun MidiShare ()
  "returns true if MidiShare is installed"
  (if (null *midishare*) 0 1))

(defun MidiGetVersion ()
  "Emulated MidiShare version, in hundredths (186 = 1.86, the last version of 2013)."
  186)

(defun nullptrp (x)
  "The null pointer of the emulation is NIL."
  (null x))

(defun nullptr ()
  "The null pointer of the emulation is NIL."
  nil)

;;; ------------------------------------------------------------------ memory

;;; The Lisp garbage collector stands for MidiShare's cell memory. The functions that measure
;;; it return a large constant amount, so that the space checks (open-play-session:
;;; MidiFreeSpace <= 100000 → MidiGrowSpace) do nothing. Freeing a cell does nothing: it is
;;; reclaimed when nothing refers to it any more.

(defconstant +cells+ 10000000 "Number of cells announced by the emulation.")

(defun MidiFreeSpace () "Amount of free MidiShare cells" +cells+)
(defun MidiTotalSpace () "Total amount of cells" +cells+)
(defun MidiGrowSpace (n) "Returns the number of cells added: here N, doing nothing." n)

;;; ------------------------------------------------------------------ events

;;; A TMidiEv cell: link, date (unsigned long), evType, refNum, port, chan (bytes), then info,
;;; 4 bytes that each type reads in its own way (C union, little-endian on i386): pitch and
;;; vel at bytes 0 and 1, dur at bytes 2 and 3, two shorts for the 14-bit parameters, a long
;;; for the tempo. Long events (sysex, texts) store their bytes in an adjustable vector (EXT),
;;; instead of MidiShare's chain of cells. Private events and tasks store their 4 values there.
;;;
;;; The duration of a note is an unsigned short in MidiShare's C (MidiShare.h, msEvents.c),
;;; which MidiShare, its driver and the Player read as unsigned (0 to 65,535). The 2013 CFFI
;;; interface declared it :short: the Lisp accessor dur therefore reads it as signed (40,000
;;; gives -25,536). Both readings concern the same 16 bits.

(deftype byte8 () '(unsigned-byte 8))

(defstruct (ev (:constructor %new-ev (type)) (:copier %copy-ev))
  "MidiShare event."
  (link nil)
  (date 0)
  (type 0)
  (refnum #xff)
  (port 0)
  (chan 0)
  (info (make-array 4 :element-type 'byte8 :initial-element 0))
  (ext nil))

(defmethod print-object ((e ev) stream)
  (print-unreadable-object (e stream)
    (format stream "MidiEv type ~D date ~D port ~D chan ~D info ~{~D~^ ~}"
            (ev-type e) (ev-date e) (ev-port e) (ev-chan e) (coerce (ev-info e) 'list))))

(defun allocation (type)
  "Allocation of an event of type TYPE (InitNewEvMth tables of msEvents.c): :small (one cell),
:long (cell and adjustable data), :private (cell and 4 values), NIL for a reserved type, which
MidiNewEv refuses."
  (cond ((<= type typeReset) :small)
        ((<= type typeStream) :long)
        ((<= type typeDProcess) :private)
        ((<= type typeSeqNum) :small)
        ((<= type typeCuePoint) :long)
        ((= type typeSpecific) :long)
        ((<= type typeApplAlarm) :small)
        ((< type typedead) nil)
        (t :private)))

(defun field-kind (type)
  "How the fields of an event of type TYPE are read and written (InitSetFieldMth and
InitGetFieldMth tables of msEvents.c)."
  (cond ((<= type typeReset) :small)
        ((<= type typeStream) :long)
        ((<= type typeDProcess) :private)
        ((= type typeQFrame) :small)
        ((<= type typeSeqNum) :p16)
        ((<= type typeCuePoint) :long)
        ((<= type typeEndTrack) :small)
        ((= type typeTempo) :tempo)
        ((= type typeSMPTEOffset) :smpte)
        ((= type typeTimeSign) :time-sign)
        ((= type typeKeySign) :key-sign)
        ((= type typeSpecific) :long)
        ((= type typePortPrefix) :small)
        ((= type typeRcvAlarm) :undefined)
        ((= type typeApplAlarm) :tempo)
        ((< type typedead) :undefined)
        (t :private)))

(defun MidiNewEv (typeNum)
  "Allocate a new MidiEvent"
  (let* ((type (byte8 typeNum))
         (kind (allocation type)))
    (when kind
      (let ((e (%new-ev type)))
        (case kind
          (:long (setf (ev-ext e) (make-array 0 :element-type 'byte8 :adjustable t :fill-pointer 0)))
          (:private (setf (ev-ext e) (make-array 4 :initial-element 0))))
        e))))

(defun MidiCopyEv (ev)
  "Duplicate a MidiEvent"
  (when (and ev (allocation (ev-type ev)))
    (let ((copy (%copy-ev ev))
          (ext (ev-ext ev)))
      (setf (ev-info copy) (copy-seq (ev-info ev)))
      (when ext
        (setf (ev-ext copy)
              (if (array-has-fill-pointer-p ext)
                  (make-array (length ext) :element-type 'byte8 :adjustable t
                                           :fill-pointer (length ext) :initial-contents ext)
                  (copy-seq ext))))
      copy)))

(defun MidiFreeEv (ev)
  "Free a MidiEvent"
  (declare (ignore ev))
  (values))

(defun MidiNewCell ()
  "Allocate a basic Cell"
  (%new-ev 0))

(defun MidiFreeCell (cell)
  "Delete a basic Cell"
  (declare (ignore cell))
  (values))

;;; ------------------------------------------------------------------ fields (msEvents.c)

(defun info-16 (e i)
  "The I-th short of the info part of E (bytes 2I and 2I+1)."
  (let ((d (ev-info e)))
    (s16 (logior (aref d (* 2 i)) (ash (aref d (1+ (* 2 i))) 8)))))

(defun set-info-16 (e i v)
  "Writes V, truncated to 16 bits, into the I-th short of the info part of E."
  (let ((d (ev-info e)) (u (ldb (byte 16 0) v)))
    (setf (aref d (* 2 i)) (ldb (byte 8 0) u)
          (aref d (1+ (* 2 i))) (ldb (byte 8 8) u))))

(defun info-32 (e)
  "The info part of E read as an unsigned long."
  (let ((d (ev-info e)))
    (logior (aref d 0) (ash (aref d 1) 8) (ash (aref d 2) 16) (ash (aref d 3) 24))))

(defun set-info-32 (e v)
  "Writes V, truncated to 32 bits, into the info part of E."
  (let ((d (ev-info e)) (u (ldb (byte 32 0) v)))
    (dotimes (i 4) (setf (aref d i) (ldb (byte 8 (* 8 i)) u)))))

(defparameter +smpte-masks+ #(#x06000000 #x1F000000 #x00FC0000 #x0003F000 #x00000F80 #x0000007F)
  "smpteMask of msEvents.c.")
(defparameter +smpte-shifts+ #(29 24 18 12 7 0) "smpteShft of msEvents.c.")

(defun field-count (e)
  "Number of fields of E (InitCountFieldsMth table of msEvents.c)."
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
  (if ev (field-count ev) 0))

(defun MidiSetField (ev f v)
  "Set a field of a MidiEvent. An index outside the fields of the type is ignored, as in
MidiShare."
  (when ev
    (let ((d (ev-info ev)) (ext (ev-ext ev)))
      (ecase (field-kind (ev-type ev))
        (:small (cond ((<= 0 f 1) (setf (aref d f) (byte8 v)))
                      ((= f 2) (set-info-16 ev 1 v))))
        (:p16 (when (<= 0 f 1) (set-info-16 ev f v)))
        (:tempo (when (= f 0) (set-info-32 ev v)))
        ;; SetFSMPTEOffset adds the bits with an OR, without clearing the old ones.
        (:smpte (when (<= 0 f 5)
                  (set-info-32 ev (logior (info-32 ev)
                                          (logand (ash v (aref +smpte-shifts+ f))
                                                  (aref +smpte-masks+ f))))))
        (:time-sign (when (<= 0 f 3) (setf (aref d f) (byte8 v))))
        (:key-sign (when (<= 0 f 1) (setf (aref d f) (byte8 v))))
        (:long (when (and (<= 0 f) (< f (length ext))) (setf (aref ext f) (byte8 v))))
        (:private (when (<= 0 f 3) (setf (aref ext f) v)))
        (:undefined nil))))
  (values))

(defun MidiGetField (ev f)
  "Get a field of a MidiEvent. An index outside the fields of the type returns 0, except for a
small event, where any index from 2 on returns the duration (GetFSmallEv)."
  (if (null ev)
      0
      (let ((d (ev-info ev)) (ext (ev-ext ev)))
        (ecase (field-kind (ev-type ev))
          (:small (if (<= 0 f 1) (aref d f) (c-duration ev)))
          (:p16 (if (<= 0 f 1) (info-16 ev f) 0))
          (:tempo (s32 (info-32 ev)))
          (:smpte (if (<= 0 f 5)
                      (ash (logand (info-32 ev) (aref +smpte-masks+ f)) (- (aref +smpte-shifts+ f)))
                      0))
          (:time-sign (if (<= 0 f 3) (aref d f) 0))
          (:key-sign (if (<= 0 f 1) (aref d f) 0))
          (:long (if (and (<= 0 f) (< f (length ext))) (aref ext f) 0))
          (:private (if (<= 0 f 3) (aref ext f) 0))
          (:undefined 0)))))

(defun MidiAddField (ev val)
  "Append a field to a MidiEvent (only for sysex and stream)"
  (when (and ev (eq (field-kind (ev-type ev)) :long))
    (vector-push-extend (byte8 val) (ev-ext ev)))
  (values))

;;; ------------------------------------------------------------------ accessors (original)

;;; Same functions as the CFFI interface: (date e) reads, (date e d) writes and returns d. As
;;; in the original, the accessors that write with (if v …) cannot write NIL, and those that
;;; read the C structure directly (pitch, vel, dur…) ignore the type.

(defmacro define-accessor (name doc reader writer)
  "Defines NAME, which reads with READER, or writes V with WRITER and then returns V."
  `(defun ,name (e &optional v)
     ,doc
     (if v (progn ,writer v) ,reader)))

;;; Functions common to every type of event

(defun link (e &optional (d nil d?))
  "read or set the link of an event"
  (if d? (setf (ev-link e) d) (ev-link e)))

(define-accessor date "read or set the date of an event"
  (ev-date e) (setf (ev-date e) (ldb (byte 32 0) v)))
(define-accessor evtype "read.set the type of an event. Be careful"
  (ev-type e) (setf (ev-type e) (byte8 v)))
(define-accessor ref "read or set the reference number of an event"
  (ev-refnum e) (setf (ev-refnum e) (byte8 v)))
(define-accessor port "read or set the port number of an event"
  (ev-port e) (setf (ev-port e) (byte8 v)))
(define-accessor chan "read or set the chan number of an event"
  (ev-chan e) (setf (ev-chan e) (byte8 v)))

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

(define-accessor pitch "read or set the pitch of an event"
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (byte8 v)))
(define-accessor vel "read or set the velocity of an event"
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (byte8 v)))
(define-accessor dur "read or set the duration of an event (read as signed, like the :short
of the CFFI interface)"
  (info-16 e 1) (set-info-16 e 1 v))

(defun c-duration (e)
  "The duration of note E as MidiShare's C reads it: unsigned short, 0 to 65,535."
  (ldb (byte 16 0) (info-16 e 1)))

;;; Specific to other types of events

(defun linkSE (e &optional (d nil d?))
  "read or set the link of an SEXevent (here, the vector of its bytes)"
  (if d? (setf (ev-ext e) d) (ev-ext e)))

(defun linkST (e &optional (d nil d?))
  "read or set the link of an STevent (here, the vector of its 4 values)"
  (if d? (setf (ev-ext e) d) (ev-ext e)))

(define-accessor kpress "Key pressure (vel byte)."
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (byte8 v)))
(define-accessor ctrl "Controller number (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor param "Parameter number (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor num "Sequence number (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor prefix "Channel or port prefix (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor tempo "Tempo, in microseconds per quarter note (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor seconds "Seconds of an SMPTE offset (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor subframes "Subframes of an SMPTE offset (field 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(define-accessor valint "Value (field 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(define-accessor pgm "Program number (pitch byte)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (byte8 v)))

(defun bend (e &optional v)
  "read or set the bend value of an event"
  (if v
    (multiple-value-bind (ms7b ls7b) (floor (+ v 8192) 128)
      (pitch e ls7b)
      (vel e ms7b))
    (- (+ (pitch e) (* 128 (vel e))) 8192)))

(defun clk (e &optional v)
  "Position of a song position, in MIDI clocks."
  (if v
    (multiple-value-bind (ms7b ls7b) (floor (round (/ v 6)) 128)
      (pitch e ls7b)
      (vel e ms7b))
    (* 6 (+ (pitch e) (* 128 (vel e))))))

(define-accessor song "Song number (pitch byte)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (byte8 v)))

(defun fields (e &optional v)
  "Reads all the fields of E, or appends the fields of the list V."
  (if v
    (let ((e e)) (mapc #'(lambda (f) (MidiAddField e f)) v))
    (let (l (e e))
      (dotimes (i (MidiCountFields e))
        (push (MidiGetField e i) l)) (nreverse l))))

(defun text (e &optional s)
  "Reads the text of E, or appends the characters of S."
  (if s
    (fields e (map 'list #'char-code s))
    (map 'string #'code-char (fields e))))

(define-accessor fmsg "Type of a quarter frame (pitch byte)."
  (aref (ev-info e) 0) (setf (aref (ev-info e) 0) (byte8 v)))
(define-accessor fcount "Value of a quarter frame (vel byte)."
  (aref (ev-info e) 1) (setf (aref (ev-info e) 1) (byte8 v)))
(define-accessor tsnum "Numerator of a time signature (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))
(define-accessor tsdenom "Denominator of a time signature (field 1)." (MidiGetField e 1) (MidiSetField e 1 v))
(define-accessor tsclick "Clocks per click (field 2)." (MidiGetField e 2) (MidiSetField e 2 v))
(define-accessor tsquarter "Thirty-second notes per quarter note (field 3)." (MidiGetField e 3) (MidiSetField e 3 v))
(define-accessor alteration "Accidentals of a key signature (field 0)." (MidiGetField e 0) (MidiSetField e 0 v))

(defun minor-scale (e &optional v)
  "Minor mode of a key signature (field 1). As in the original, false cannot be written."
  (if v
    (MidiSetField e 1 (if v 1 0))
    (= 1 (MidiGetField e 1))))

(defun info (e &optional d)
  "read or set the info of an event"
  (if d
    (error "info: Attempt to setf an aggregate slot (midiEv.info)")
    (ev-info e)))

;;; ------------------------------------------------------------------ sequences (msSeq.c)

(defstruct (seq (:constructor MidiNewSeq ()) (:copier nil))
  "MidiShare sequence: events chained by link, from the first to the last."
  (first nil)
  (last nil))

(defmethod print-object ((s seq) stream)
  (print-unreadable-object (s stream)
    (format stream "MidiSeq ~D événements"
            (loop for e = (seq-first s) then (ev-link e) while e count t))))

(defun firstEv (s &optional (e nil e?))
  "read or set the first event of a sequence"
  (if e? (setf (seq-first s) e) (seq-first s)))

(defun lastEv (s &optional (e nil e?))
  "read or set the last event of a sequence"
  (if e? (setf (seq-last s) e) (seq-last s)))

(defun MidiAddSeq (seq ev)
  "Add an event to a sequence: at its date, after the events of the same date."
  (when (and seq ev)
    (let ((date (ev-date ev))
          (current (seq-first seq)))
      (cond ((null current)
             (setf (ev-link ev) nil
                   (seq-first seq) ev
                   (seq-last seq) ev))
            ((< date (ev-date current))
             (setf (ev-link ev) current
                   (seq-first seq) ev))
            ((>= date (ev-date (seq-last seq)))
             (setf (ev-link ev) nil
                   (ev-link (seq-last seq)) ev
                   (seq-last seq) ev))
            (t
             (loop while current
                   do (when (> (ev-date (ev-link current)) date)
                        (setf (ev-link ev) (ev-link current)
                              (ev-link current) ev)
                        (return))
                      (setf current (ev-link current)))))))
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
            do (let ((next (ev-link e)))
                 (funcall proc e)
                 (setf e next)))))
  (values))

;;; ------------------------------------------------------------------ clock

(defvar *clock* :real
  "Clock of the emulation: :REAL (a thread follows real time) or :SIMULATED (time only
advances through advance-to).")

(defvar *origin* (get-internal-real-time)
  "Instant (in internal units) used as date 0 by the real clock.")

(defvar *simulated-time* 0 "Current date of the simulated clock, in milliseconds.")

(defvar *tick-time* nil
  "Date of the tick being processed, bound in the thread that processes it: as in MidiShare,
MidiGetTime returns the date of the tick there.")

(defun real-time-ms ()
  "Milliseconds elapsed since *origin*."
  (floor (* (- (get-internal-real-time) *origin*) 1000) internal-time-units-per-second))

(defun MidiGetTime ()
  "Current MidiShare date, in milliseconds."
  (cond (*tick-time*)
        ((eq *clock* :simulated) *simulated-time*)
        (t (real-time-ms))))

;;; ------------------------------------------------------------------ queues

(defstruct (fifo (:constructor make-fifo ()))
  "Queue (first in, first out)."
  (head '())
  (tail '())
  (size 0))

(defun fifo-put (f x)
  "Puts X at the end of the queue F."
  (let ((cell (list x)))
    (if (fifo-head f)
        (setf (cdr (fifo-tail f)) cell)
        (setf (fifo-head f) cell))
    (setf (fifo-tail f) cell)
    (incf (fifo-size f))))

(defun fifo-take (f)
  "Removes and returns the first element of F, or NIL."
  (let ((cell (fifo-head f)))
    (when cell
      (setf (fifo-head f) (cdr cell))
      (unless (fifo-head f) (setf (fifo-tail f) nil))
      (decf (fifo-size f))
      (car cell))))

(defun fifo-clear (f)
  "Empties the queue F."
  (setf (fifo-head f) nil (fifo-tail f) nil (fifo-size f) 0))

;;; ------------------------------------------------------------------ applications

(defconstant +max-appls+ 128 "Number of reference numbers (0 included).")

(defstruct (appl (:constructor make-appl (name refnum)))
  "An open MidiShare application."
  name
  refnum
  (info nil)
  (filter nil)
  (rcv-alarm nil)
  (appl-alarm nil)
  (destinations '())                    ; applications connected as outputs, the last one first
  (rcv (make-fifo))                     ; received events
  (dtasks (make-fifo))                  ; deferred tasks that are due
  (active nil))                         ; has received during the current tick

(defvar *appls* (let ((v (make-array +max-appls+ :initial-element nil)))
                  (setf (aref v 0) (make-appl "MidiShare" 0))
                  v)
  "Open applications, by reference number. Number 0 is MidiShare itself.")

(defun appl (refnum)
  "The open application with number REFNUM, or NIL (CheckRefNum)."
  (and (integerp refnum) (< -1 refnum +max-appls+) (aref *appls* refnum)))

(defun call-appl-alarms (refnum code)
  "Calls the context alarm of every application that has one (CallAlarm, msAlarms.c)."
  (let ((argument (logior (ash refnum 16) (logand code #xffff))))
    (loop for a across *appls*
          when (and a (appl-appl-alarm a))
            do (guarded-call "une alarme de contexte" (appl-appl-alarm a) (appl-refnum a) argument))))

(defun MidiCountAppls ()
  "Give the number of MidiShare applications currently opened"
  (count-if-not #'null *appls*))

(defun MidiGetIndAppl (index)
  "Reference number of the INDEX-th open application (from 1 to MidiCountAppls)."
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
  (let ((r (with-lock-held
             (let ((r (position nil *appls* :start 1)))
               (when r (setf (aref *appls* r) (make-appl name r)))
               r))))
    (cond ((null r) MIDIerrSpace)
          (t (call-appl-alarms r MIDIOpenAppl) r))))

(defun MidiClose (refNum)
  "Close an opened MidiShare application from its reference number"
  (when (and (appl refNum) (> refNum 0))
    (with-lock-held
      (let ((a (aref *appls* refNum)))
        (setf (aref *appls* refNum) nil)
        (fifo-clear (appl-rcv a))
        (fifo-clear (appl-dtasks a))
        (loop for b across *appls*
              when b do (setf (appl-destinations b) (remove a (appl-destinations b))))))
    (call-appl-alarms refNum MIDICloseAppl))
  (values))

(defun MidiGetName (refNum)
  "Give the name of a MidiShare application from its reference number"
  (let ((a (appl refNum))) (and a (appl-name a))))

(defun MidiSetName (refNum name)
  "Change the name of a MidiShare application"
  (let ((a (appl refNum)))
    (when a
      (setf (appl-name a) name)
      (call-appl-alarms refNum MIDIChgName)))
  (values))

(defun MidiGetInfo (refNum)
  "Information area of the application."
  (let ((a (appl refNum))) (and a (appl-info a))))

(defun MidiSetInfo (refNum p)
  "Changes the information area of the application."
  (let ((a (appl refNum))) (when a (setf (appl-info a) p)) (values)))

;;; ------------------------------------------------------------------ filters

(defstruct (filter (:constructor MidiNewFilter ()))
  "Input filter: one bit per port (256), per type (256) and per channel (16), 1 if accepted.
A new filter refuses everything: midi-new-filter (2-MidiShare-Extension.lisp) then explicitly
accepts what it is asked to."
  (ports (make-array 256 :element-type 'bit :initial-element 0))
  (types (make-array 256 :element-type 'bit :initial-element 0))
  (chans (make-array 16 :element-type 'bit :initial-element 0)))

(defun MidiFreeFilter (f) "Frees a filter: nothing to do." (declare (ignore f)) (values))

(defun MidiAcceptChan (f c s) "Change the chan state of a filter"
  (setf (sbit (filter-chans f) c) (if (true-p s) 1 0)) (values))
(defun MidiAcceptType (f c s) "Change the type state of a filter"
  (setf (sbit (filter-types f) c) (if (true-p s) 1 0)) (values))
(defun MidiAcceptPort (f c s) "Change the port state of a filter"
  (setf (sbit (filter-ports f) c) (if (true-p s) 1 0)) (values))

(defun MidiIsAcceptedChan (f c) "Returns the chan state of a filter" (sbit (filter-chans f) c))
(defun MidiIsAcceptedType (f c) "Returns the type state of a filter" (sbit (filter-types f) c))
(defun MidiIsAcceptedPort (f c) "Returns the port state of a filter" (sbit (filter-ports f) c))

(defun MidiGetFilter (refNum)
  "Give a pointer to the input filter record of a MidiShare application. Give NIL if no filter is installed"
  (let ((a (appl refNum))) (and a (appl-filter a))))

(defun MidiSetFilter (refNum p)
  "Install an input filter. The argument p is a pointer to a filter record."
  (let ((a (appl refNum))) (when a (setf (appl-filter a) p)) (values)))

(defun accepts-p (filter ev)
  "True if FILTER lets EV through (Propose, msHandler.c): port and type, and channel for
channel events only."
  (or (null filter)
      (let ((type (ev-type ev)))
        (and (= 1 (sbit (filter-ports filter) (ev-port ev)))
             (= 1 (sbit (filter-types filter) type))
             (or (> type typePitchWheel)
                 (= 1 (sbit (filter-chans filter) (logand (ev-chan ev) #x0f))))))))

;;; ------------------------------------------------------------------ alarms

(defun MidiGetRcvAlarm (refNum) "Installed receive alarm."
  (let ((a (appl refNum))) (and a (appl-rcv-alarm a))))
(defun MidiSetRcvAlarm (refNum alarm)
  "Install a receive alarm: a function of (refnum), called after each tick where the
application has received events. NIL removes it."
  (let ((a (appl refNum))) (when a (setf (appl-rcv-alarm a) alarm)) (values)))
(defun MidiGetApplAlarm (refNum) "Installed context alarm."
  (let ((a (appl refNum))) (and a (appl-appl-alarm a))))
(defun MidiSetApplAlarm (refNum alarm)
  "Installs a context alarm: a function of (refnum code), where code is
(refnum of the application concerned × 65536) + MIDIOpenAppl, MIDICloseAppl, MIDIChgName…"
  (let ((a (appl refNum))) (when a (setf (appl-appl-alarm a) alarm)) (values)))

;;; ------------------------------------------------------------------ connections and ports

(defun MidiConnect (src dst s)
  "Connect or disconnect two MidiShare applications"
  (let ((a (appl src)) (b (appl dst)) (changed nil))
    (when (and a b)
      (with-lock-held
        (cond ((and (true-p s) (not (member b (appl-destinations a))))
               (push b (appl-destinations a))
               (setf changed t))
              ((and (not (true-p s)) (member b (appl-destinations a)))
               (setf (appl-destinations a) (remove b (appl-destinations a)))
               (setf changed t))))
      (when changed (call-appl-alarms src MIDIChgConnect))))
  (values))

(defun MidiIsConnected (src dst)
  "Test if two MidiShare applications are connected"
  (let ((a (appl src)) (b (appl dst)))
    (c-boolean (and a b (member b (appl-destinations a))))))

(defvar *port-states* (make-array 256 :element-type 'bit :initial-element 1)
  "State (open 1, closed 0) of the 256 MidiShare ports.")

(defun MidiGetPortState (port) "State of a port." (sbit *port-states* port))
(defun MidiSetPortState (port state) "Opens or closes a port."
  (setf (sbit *port-states* port) (if (true-p state) 1 0)) (values))

;;; ------------------------------------------------------------------ scheduler

;;; The events to dispatch wait in a heap, ordered by (date, rank, order): an event scheduled
;;; at a date already past goes out at the next tick with rank 0, before those of rank 1
;;; already due at that tick ("late" list of msSorter.c); at equal date and rank, the sending
;;; order is kept.

(defstruct (pending (:constructor pending (date rank order ev)))
  "An event waiting to be dispatched."
  date rank order ev)

(defun before-p (a b)
  "True if pending entry A comes before B."
  (or (< (pending-date a) (pending-date b))
      (and (= (pending-date a) (pending-date b))
           (or (< (pending-rank a) (pending-rank b))
               (and (= (pending-rank a) (pending-rank b))
                    (< (pending-order a) (pending-order b)))))))

(defvar *heap* (make-array 256 :adjustable t :fill-pointer 0) "Pending entries (binary heap).")
(defvar *send-counter* 0 "Sending counter, to keep the order at equal dates.")

(defun heap-push (x)
  "Adds the pending entry X to the heap."
  (vector-push-extend x *heap*)
  (let ((i (1- (fill-pointer *heap*))))
    (loop while (> i 0)
          do (let ((p (floor (1- i) 2)))
               (if (before-p (aref *heap* i) (aref *heap* p))
                   (progn (rotatef (aref *heap* i) (aref *heap* p)) (setf i p))
                   (return))))))

(defun heap-pop ()
  "Removes and returns the first pending entry of the heap."
  (let* ((first-entry (aref *heap* 0))
         (last-entry (vector-pop *heap*))
         (n (fill-pointer *heap*)))
    (when (> n 0)
      (setf (aref *heap* 0) last-entry)
      (let ((i 0))
        (loop
          (let* ((l (1+ (* 2 i))) (r (1+ l)) (m i))
            (when (and (< l n) (before-p (aref *heap* l) (aref *heap* m))) (setf m l))
            (when (and (< r n) (before-p (aref *heap* r) (aref *heap* m))) (setf m r))
            (when (= m i) (return))
            (rotatef (aref *heap* i) (aref *heap* m))
            (setf i m)))))
    first-entry))

(defun next-date ()
  "Date of the first pending entry, or NIL if nothing is waiting."
  (and (plusp (fill-pointer *heap*)) (pending-date (aref *heap* 0))))

(defun schedule (ev)
  "Hands EV to the scheduler (fifoput into the sorter's list)."
  (with-lock-held
    (let ((now (MidiGetTime))
          (d (ev-date ev)))
      (if (> d now)
          (heap-push (pending d 1 (incf *send-counter*) ev))
          (heap-push (pending (1+ now) 0 (incf *send-counter*) ev))))
    (ensure-clock)
    (wake-clock)))

(defvar *active-appls* '() "Applications that received during the current tick, the last one first.")

(defun raw-accept (a ev)
  "Puts EV into the receive queue of A (RawAccept)."
  (setf (ev-link ev) nil)
  (fifo-put (appl-rcv a) ev)
  (unless (appl-active a)
    (setf (appl-active a) t)
    (push a *active-appls*)))

(defun propose (a ev)
  "Proposes a copy of EV to application A, if its filter accepts it (Propose and Accept)."
  (when (accepts-p (appl-filter a) ev)
    (let ((copy (MidiCopyEv ev)))
      (when copy
        (if (= (appl-refnum a) 0)
            (driver-output copy)
            (raw-accept a copy))))))

(defun dispatch-event (ev)
  "Dispatches an event that is due (DispatchEvents, msHandler.c)."
  (let ((type (ev-type ev)))
    (unless (>= type typeReserved)
      (let* ((r (logand (ev-refnum ev) #x7f))
             (a (appl r)))
        (when a
          (cond ((or (>= type typeQFrame) (< type typePrivate))
                 (if (logbitp 7 (ev-refnum ev))
                     (progn (setf (ev-refnum ev) r)
                            (if (= r 0) (driver-output ev) (raw-accept a ev)))
                     (dolist (b (appl-destinations a)) (propose b ev))))
                ((= type typeProcess)
                 (let ((x (ev-ext ev)))
                   (guarded-call "une tâche" (aref x 0) (ev-date ev) (ev-refnum ev)
                                 (aref x 1) (aref x 2) (aref x 3))))
                ((= type typeDProcess)
                 (fifo-put (appl-dtasks a) ev))
                (t (raw-accept a ev))))))))

(defun rcv-alarm-loop ()
  "Calls the receive alarm of every application that has received (RcvAlarmLoop)."
  (let ((actives (reverse *active-appls*)))
    (setf *active-appls* '())
    (dolist (a actives)
      (setf (appl-active a) nil)
      (let ((alarm (appl-rcv-alarm a)))
        (when (and alarm (eq a (appl (appl-refnum a))))
          (guarded-call "une alarme de réception" alarm (appl-refnum a)))))))

;;; Lateness of the real clock: how long after its date each tick is processed (a tick is a date
;;; with pending entries; the clock sleeps between them). A tick late by more than a millisecond
;;; or two means the clock thread was held up (garbage collection, load); the trial journal
;;; (lisp/essai-session.lisp) reports these figures.

(defvar *ticks-processed* 0 "Ticks processed by the real clock since the last reset.")
(defvar *max-lateness* 0 "Largest lateness of a tick of the real clock (ms) since the last reset.")
(defvar *late-ticks* 0 "Ticks of the real clock processed more than 2 ms late since the last reset.")

(defun reset-lateness ()
  "Resets the lateness figures of the real clock; returns their previous values:
ticks processed, largest lateness (ms), ticks more than 2 ms late."
  (with-lock-held
    (multiple-value-prog1 (values *ticks-processed* *max-lateness* *late-ticks*)
      (setf *ticks-processed* 0 *max-lateness* 0 *late-ticks* 0))))

(defun note-lateness (tick)
  "Records the lateness of TICK, processed now by the real clock."
  (let ((late (- (real-time-ms) tick)))
    (incf *ticks-processed*)
    (when (> late *max-lateness*) (setf *max-lateness* late))
    (when (> late 2) (incf *late-ticks*))))

(defun process-until (limit)
  "Processes, tick by tick, every pending entry up to date LIMIT included (lock held)."
  (loop for tick = (next-date)
        while (and tick (<= tick limit))
        do (when (eq *clock* :real) (note-lateness tick))
           (let ((ready '()))
             (loop while (eql (next-date) tick)
                   do (push (pending-ev (heap-pop)) ready))
             (let ((*tick-time* tick))
               (when (eq *clock* :simulated) (setf *simulated-time* tick))
               (dolist (ev (nreverse ready)) (dispatch-event ev))
               (rcv-alarm-loop)))))

;;; Real clock: a thread waits for the next pending entry, under the lock, which it only
;;; releases while waiting. It waits a little less than needed, then in steps of 0.2 ms.

(defvar *clock-thread* nil "Thread of the real clock, if it is running.")
(defvar *clock-stop* nil "True to ask the clock thread to stop.")

(defun clock-loop ()
  "Body of the real clock thread."
  (with-lock-held
    (loop until *clock-stop*
          do (let ((next (next-date)))
               (if (null next)
                   (wait-signal nil)
                   (let ((delay (- next (real-time-ms))))
                     (cond ((> delay 2) (wait-signal (/ (- delay 1) 1000.0)))
                           ((> delay 0) (wait-signal 0.0002))
                           (t (process-until (real-time-ms))))))))
    (setf *clock-thread* nil)))

(defun ensure-clock ()
  "Starts the real clock thread if it is not running (lock held)."
  (when (and (eq *clock* :real) (null *clock-thread*))
    (setf *clock-stop* nil
          *clock-thread* (start-thread "horloge MidiShare" #'clock-loop))))

(defun stop-clock ()
  "Stops the real clock thread, if it is running, and waits for its end."
  (let ((thread (with-lock-held
                  (setf *clock-stop* t)
                  (wake-clock)
                  *clock-thread*)))
    (when thread (join-thread thread))
    (setf *clock-thread* nil *clock-stop* nil)
    (values)))

(defun simulated-clock (&optional (start 0))
  "Switches to the simulated clock, at date START (in ms). The pending entries are kept."
  (stop-clock)
  (with-lock-held
    (setf *clock* :simulated
          *simulated-time* start))
  (values))

(defun real-clock ()
  "Returns to the real clock, which resumes from the current date of the simulated clock."
  (with-lock-held
    (when (eq *clock* :simulated)
      (setf *origin* (- (get-internal-real-time)
                        (floor (* *simulated-time* internal-time-units-per-second) 1000))))
    (setf *clock* :real)
    (when (next-date) (ensure-clock) (wake-clock)))
  (values))

(defun advance-to (date)
  "Simulated clock: processes every tick up to DATE included, then sets the current date there."
  (unless (eq *clock* :simulated)
    (error "advance-to : l'horloge n'est pas simulée."))
  (with-lock-held
    (process-until date)
    (setf *simulated-time* (max *simulated-time* date)))
  (values))

(defun advance (ms)
  "Simulated clock: advances by MS milliseconds."
  (advance-to (+ (MidiGetTime) ms)))

(defun reset-emulation ()
  "Resets the emulation (for tests): real clock stopped, pending entries forgotten,
applications closed, MidiShare's connections cleared."
  (stop-clock)
  (with-lock-held
    (setf (fill-pointer *heap*) 0
          *active-appls* '())
    (loop for r from 1 below +max-appls+ do (setf (aref *appls* r) nil))
    (let ((ms (aref *appls* 0)))
      (setf (appl-destinations ms) '())
      (fifo-clear (appl-rcv ms))
      (fifo-clear (appl-dtasks ms))))
  (values))

;;; ------------------------------------------------------------------ sending (msXmtRcv.c)

(defun MidiSendIm (refNum ev)
  "send an event now"
  (when ev
    (setf (ev-refnum ev) (byte8 refNum)
          (ev-date ev) (ldb (byte 32 0) (MidiGetTime)))
    (schedule ev))
  (values))

(defun MidiSend (refNum ev)
  "send an event using its own date"
  (when ev
    (setf (ev-refnum ev) (byte8 refNum))
    (schedule ev))
  (values))

(defun MidiSendAt (refNum ev date)
  "send an event at date <date>"
  (when ev
    (setf (ev-refnum ev) (byte8 refNum)
          (ev-date ev) (ldb (byte 32 0) date))
    (schedule ev))
  (values))

;;; ------------------------------------------------------------------ receiving

(defun MidiCountEvs (refNum)
  "Give the number of events waiting in the reception fifo"
  (let ((a (appl refNum)))
    (if a (with-lock-held (fifo-size (appl-rcv a))) 0)))

(defun MidiGetEv (refNum)
  "Read an event from the reception fifo"
  (let ((a (appl refNum)))
    (and a (with-lock-held (fifo-take (appl-rcv a))))))

(defun MidiAvailEv (refNum)
  "Get a pointer to the first event in the fifo without removing it"
  (let ((a (appl refNum)))
    (and a (with-lock-held (car (fifo-head (appl-rcv a)))))))

(defun MidiFlushEvs (refNum)
  "Delete all the events waiting in the fifo"
  (let ((a (appl refNum)))
    (when a (with-lock-held (fifo-clear (appl-rcv a)))))
  (values))

;;; ------------------------------------------------------------------ shared data (msMail.c)

;;; A memory address becomes a cons cell: its CAR holds the value.

(defun MidiReadSync (adrMem)
  "Read and clear a memory address (not-interruptible)"
  (with-lock-held (prog1 (car adrMem) (setf (car adrMem) nil))))

(defun MidiWriteSync (adrMem val)
  "Writes VAL at the address and returns the old content (msMail.c)."
  (with-lock-held (prog1 (car adrMem) (setf (car adrMem) val))))

;;; ------------------------------------------------------------------ tasks (msTasks.c)

;;; A task is a Lisp function of (date refnum a1 a2 a3). Those of MidiTask and MidiCall are
;;; called by the clock at their date. Those of MidiDTask are put, at their date, into the
;;; application's queue, which runs them with MidiExec1DTask.

(defun new-task (type proc date refnum a1 a2 a3)
  "Creates and schedules the event of a task (MSTask, MSDTask)."
  (let* ((e (MidiNewEv type))
         (x (ev-ext e)))
    (setf (ev-date e) (ldb (byte 32 0) date)
          (ev-refnum e) (byte8 refnum)
          (aref x 0) proc (aref x 1) a1 (aref x 2) a2 (aref x 3) a3)
    (schedule e)
    e))

(defun MidiCall (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>"
  (new-task typeProcess proc date refNum arg1 arg2 arg3)
  (values))

(defun MidiTask (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>. Return a pointer to the corresponding typeProcess event"
  (new-task typeProcess proc date refNum arg1 arg2 arg3))

(defun MidiDTask (proc date refNum arg1 arg2 arg3)
  "Call the routine <proc> at date <date> with arguments <arg1> <arg2> <arg3>. Return a pointer to the corresponding typeDProcess event"
  (new-task typeDProcess proc date refNum arg1 arg2 arg3))

(defun MidiForgetTask (ev)
  "Forget a previously scheduled typeProcess or typeDProcess event created by MidiTask or MidiDTask.
The event becomes typeDead: the clock will ignore it. A deferred task already put into the
application's queue is still run by MidiExec1DTask, as in MidiShare (ForgetTaskSync)."
  (with-lock-held
    (when (and ev (member (ev-type ev) (list typeProcess typeDProcess)))
      (setf (ev-type ev) typedead)))
  (values))

(defun MidiForgetTaskHdl (thdl)
  "Like MidiForgetTask, from a cons cell whose CAR designates the task (pointer to pointer in
C), which is reset to NIL."
  (with-lock-held
    (when (consp thdl)
      (MidiForgetTask (car thdl))
      (setf (car thdl) nil)))
  (values))

(defun MidiCountDTasks (refNum)
  "Give the number of typeDProcess events waiting"
  (let ((a (appl refNum)))
    (if a (with-lock-held (fifo-size (appl-dtasks a))) 0)))

(defun MidiFlushDTasks (refNum)
  "Remove all the typeDProcess events waiting"
  (let ((a (appl refNum)))
    (when a (with-lock-held (fifo-clear (appl-dtasks a)))))
  (values))

(defun MidiExec1DTask (refNum)
  "Call the next typeDProcess waiting: in the calling thread, without protection, as in C."
  (let* ((a (appl refNum))
         (ev (and a (with-lock-held (fifo-take (appl-dtasks a))))))
    (when ev
      (let ((x (ev-ext ev)))
        (funcall (aref x 0) (ev-date ev) (ev-refnum ev) (aref x 1) (aref x 2) (aref x 3)))))
  (values))

;;; ------------------------------------------------------------------ output driver

;;; What MidiShare (number 0) receives is translated into MIDI bytes as MidiShare's CoreMIDI
;;; driver did (lib/EventToMidiStream.c, msMidiInOut.c): one complete message per call, with
;;; its status byte (the driver's running status is not used: CoreMIDI wants complete
;;; messages). The data bytes are not masked to 7 bits, as in C.

(defvar *output* nil
  "Output driver: NIL (nothing goes out) or a function of (date port bytes), called by the
clock for each MIDI message. DATE is the current tick, in ms; BYTES a vector. Set it with
setf: a let binding only holds in the thread that makes it, not in the real clock's thread.")

(defun emit (port &rest bytes)
  "Hands a MIDI message to the driver."
  (when *output*
    (guarded-call "le pilote de sortie" *output* (MidiGetTime) port
                  (coerce (mapcar #'byte8 bytes) '(vector byte8)))))

(defun note-off-task (date refnum ev a2 a3)
  "Driver task that sends the end of a note (KOffTask)."
  (declare (ignore date refnum a2 a3))
  (driver-output ev))

(defun driver-output (ev)
  "Translates EV into MIDI bytes for the driver (MidiStreamPutEvent). A note goes out as a
key-on; the same cell becomes a key-on with zero velocity, dated date + dur, that a task sends."
  (let* ((type (ev-type ev))
         (c (ev-chan ev))
         (p (ev-port ev))
         (d (ev-info ev))
         (d0 (aref d 0))
         (d1 (aref d 1)))
    (cond
      ((= type typeNote)
       (emit p (+ #x90 c) d0 d1)
       (setf (ev-type ev) typeKeyOn
             (aref d 1) 0
             (ev-date ev) (ldb (byte 32 0) (+ (ev-date ev) (c-duration ev))))
       (MidiTask #'note-off-task (ev-date ev) 0 ev nil nil))
      ((= type typeKeyOn) (emit p (+ #x90 c) d0 d1))
      ((= type typeKeyOff) (emit p (+ #x80 c) d0 d1))
      ((= type typeKeyPress) (emit p (+ #xA0 c) d0 d1))
      ((= type typeCtrlChange) (emit p (+ #xB0 c) d0 d1))
      ((= type typeProgChange) (emit p (+ #xC0 c) d0))
      ((= type typeChanPress) (emit p (+ #xD0 c) d0))
      ((= type typePitchWheel) (emit p (+ #xE0 c) d0 d1))
      ((= type typeSongPos) (emit p #xF2 d0 d1))
      ((= type typeSongSel) (emit p #xF3 d0))
      ((= type typeClock) (emit p #xF8))
      ((= type typeStart) (emit p #xFA))
      ((= type typeContinue) (emit p #xFB))
      ((= type typeStop) (emit p #xFC))
      ((= type typeTune) (emit p #xF6))
      ((= type typeActiveSens) (emit p #xFE))
      ((= type typeReset) (emit p #xFF))
      ((= type typeSysEx) (apply #'emit p #xF0 (append (coerce (ev-ext ev) 'list) (list #xF7))))
      ((= type typeStream) (when (plusp (length (ev-ext ev)))
                             (apply #'emit p (coerce (ev-ext ev) 'list))))
      ((= type typeQFrame) (emit p #xF1 (+ (ash d0 4) d1)))
      ((= type typeCtrl14b)
       (let ((n (logand (info-16 ev 0) #x1F)) (v (logand (info-16 ev 1) #x3FFF)))
         (emit p (+ #xB0 c) n (ash v -7))
         (emit p (+ #xB0 c) (+ n 32) (logand v #x7F))))
      ((or (= type typeNonRegParam) (= type typeRegParam))
       (let ((n (logand (info-16 ev 0) #x3FFF)) (v (logand (info-16 ev 1) #x3FFF))
             (msb (if (= type typeNonRegParam) 99 101)))
         (emit p (+ #xB0 c) msb (ash n -7))
         (emit p (+ #xB0 c) (1- msb) (logand n #x7F))
         (emit p (+ #xB0 c) 6 (ash v -7))
         (emit p (+ #xB0 c) 38 (logand v #x7F))))
      ;; The other types (MIDI files, private…) do not go out (NullLinearizeMth).
      (t nil))))

;;; ------------------------------------------------------------------ receiving by alarm (original)

(defvar *midishare-recv* nil)

(defun midishare-callback (refnum)
  "Receive alarm of midishare-receive: passes each received event to *midishare-recv*."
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
  "Stops receiving through midishare-receive."
  (unless *midishare-recv*
    (error "midishare-receive-stop: not receiving."))
  (MidiSetRcvAlarm refnum nil)
  (MidiFlushEvs refnum)
  (setq *midishare-recv* nil)
  (values))

(defun midishare-stop-receive (refnum)
  "Name exported by the original interface for midishare-receive-stop, which it did not define."
  (midishare-receive-stop refnum))

(defun midishare-receive (refnum hook)
  "Passes to HOOK each event received by application REFNUM."
  (when *midishare-recv*
    (error "midishare-receive: already receiving."))
  (setq *midishare-recv* hook)
  (MidiSetRcvAlarm refnum #'midishare-callback)
  (values))

;;; ------------------------------------------------------------------ startup and quit (original)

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

;;; ------------------------------------------------------------------ stubs

;;; Synchronisation, SMPTE, drivers and slots: only referenced by CLCE, never called.
(to-emulate "synchronisation et slots, hors du plan : CLCE ne les appelle pas"
  MidiGetSyncInfo MidiSetSyncMode MidiGetExtTime MidiInt2ExtTime MidiExt2IntTime
  MidiTime2Smpte MidiSmpte2Time MidiCountDrivers MidiGetIndDriver MidiGetDriverInfos
  MidiGetIndSlot MidiGetSlotInfos MidiConnectSlot MidiIsSlotConnected
  MidiNewSmpteLocation MidiFreeSmpteLocation MidiNewSyncInfo MidiFreeSyncInfo)
