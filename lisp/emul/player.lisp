;;;; -*- coding: utf-8 -*-
;;;; Emulation of the MidiShare Player library: replaces
;;;; 3-XTD-CLCE/1-MidiFilePlayer/0-Player.lisp.
;;;;
;;;; Same names, same constants and same export list as the original CFFI interface, in the
;;;; MIDISHARE package. The C structures (Pos, PlayerState, MidiFileInfos) become Lisp
;;;; structures with the same accessors.
;;;;
;;;; Reference: the C++ source of the Player library, version 2.14 (kVersion), in
;;;; ~/Developpements/midishare/libraries/player/src (GRAME, LGPL). Each function names the
;;;; class it follows. The player is built on the emulated MidiShare: an application connected
;;;; to MidiShare, MidiShare tasks for the slices, a private event that comes back to the
;;;; application to stop at the end of the score.
;;;;
;;;; What the library does, and the emulation with it:
;;;;  - SetAllTrackPlayer (TPlayer::SetAllTrack, UMidi::BuildAllTrack, TPlayerScore) takes the
;;;;    sequence, turns each note into a key-on and a key-off (velocity 64, at date + duration
;;;;    read as an unsigned short), takes a tempo and a time signature at date 0 as the initial
;;;;    ones, and closes the score with a typeScoreEnd event 10 ticks after the last event.
;;;;    It is refused while the player is not idle (kErrSequencer).
;;;;  - StartPlayer (TRunningPlayer, TSyncInPlayer) stops, then plays from the beginning. Dates
;;;;    in ticks become milliseconds with the integer arithmetic of TTempoConverter (units of
;;;;    10 µs). Each slice (the events at one date) is a MidiShare task at its date; the task
;;;;    sends copies of the events with MidiSendAt at that date (TTickPlayer::PlaySlice).
;;;;  - At the end, the typeScoreEnd event comes back to the player, which stops itself
;;;;    (TEventReceiver::ReceiveStop).
;;;;  - StopPlayer stops and "chases": key-offs for the key-ons already played and not yet
;;;;    released, sustain pedal released (TChaserVisitor, TKeyOnTable, TCtrlChangeTable).
;;;;  - GetStatePlayer, GetEndScorePlayer (TScoreState::FillState) give the date in ms, the
;;;;    position in bar, beat and unit, the time signature, the tempo and the state.
;;;;
;;;; Not emulated (named stubs): recording, loops, external synchronisation and SMPTE, tempo
;;;; change by SetTempoPlayer, step by step playing, partial tracks, MIDI files.

(in-package :midishare)

(declaim (ftype function ticks->bbu-in play-slice-task SetAllTrackPlayer))

(defvar *player-framework* nil)

(defvar *refused-scores* 0
  "Scores refused by SetAllTrackPlayer since loading (player not idle, or TPQ not positive).
In Gerland, the timer of next-sequence can expire before the typeScoreEnd event, which comes
back to the player one tick after the end date: the new score is refused, StartPlayer starts
the previous one again, and the late typeScoreEnd stops it at once (TEventReceiver::ReceiveStop
stops unconditionally). The part is then a silence as long as the previous one. The trial
journal and the accelerated endurance report this count.")

(defun player-framework ()
  "Used to load the Player library: there is nothing left to load."
  (setq *player-framework* t))

(defun close-player-framework ()
    (setq *player-framework* nil))

;;; ------------------------------------------------------------------ constants (original)

(defconstant kIdle       0)
(defconstant kPause  	 1)
(defconstant kRecording  2)
(defconstant kPlaying    3)
(defconstant kWaiting    4)

(defconstant kMaxTrack	256)

(defconstant kMuteOn    1)
(defconstant kMuteOff   0)
(defconstant kSoloOn    1)
(defconstant kSoloOff   0)
(defconstant kMute      0)
(defconstant kSolo      1)

(defconstant kNoTrack	 -1)
(defconstant kEraseMode  1)
(defconstant kMixMode 	 0)

(defconstant kLoopOn  	0)
(defconstant kLoopOff 	1)

(defconstant kStepPlay  1)
(defconstant kStepMute  0)

(defconstant kInternalSync  0)
(defconstant kClockSync     1)
(defconstant kSMPTESync     2)
(defconstant kExternalSync  3)

(defconstant kNoSyncOut	    0)
(defconstant kClockSyncOut  1)

(defconstant midifile0  0)
(defconstant midifile1  1)
(defconstant midifile2  2)

(defconstant TicksPerQuarterNote  0)
(defconstant Smpte24              24)
(defconstant Smpte25              25)
(defconstant Smpte29              29)
(defconstant Smpte30              30)

(defconstant noErr               0)
(defconstant ErrOpen             1)
(defconstant ErrRead             2)
(defconstant ErrWrite            3)
(defconstant ErrVol              4)
(defconstant ErrGetInfo          5)
(defconstant ErrSetInfo          6)
(defconstant ErrMidiFileFormat   7)

(defconstant PLAYERnoErr         -1)
(defconstant PLAYERerrAppl       -2)
(defconstant PLAYERerrEvent      -3)
(defconstant PLAYERerrMemory     -4)
(defconstant PLAYERerrSequencer  -5)

;;; Internal constants of the library (TPlayerConstants.h).

(defconstant +player-version+ 214 "kVersion.")
(defconstant +type-score-end+ 19 "typeScoreEnd: private event that closes the score.")
(defconstant +end-score-offset+ 10 "kEndScoreOffset: ticks between the last event and the end.")
(defconstant +default-tpq+ 500 "kDefaultTpq.")
(defconstant +default-tempo+ 50000 "kDefaultTempo: 120 per quarter, in units of 10 µs.")
(defconstant +default-tempo-ev+ 500000 "kDefaultTempoEv: 120 per quarter, in µs.")
(defconstant +default-num+ 4)
(defconstant +default-denom+ 2)
(defconstant +default-bar+ 4 "kDefaultBar: beats per bar before any time signature.")
(defconstant +tempo-map-track+ 0 "kTempoMap: track of the initial tempo and time signature.")

;;; ------------------------------------------------------------------ position (Pos)

(defstruct (pos (:constructor MidiNewPos ()))
  "Position in bar, beat and unit."
  (bar 0) (beat 0) (unit 0))

(defun MidiFreePos (pos) (declare (ignore pos)) (values))

(defun p-bar (e &optional (d nil d?))
  (if d? (setf (pos-bar e) d) (pos-bar e)))
(defun p-beat (e &optional (d nil d?))
  (if d? (setf (pos-beat e) d) (pos-beat e)))
(defun p-unit (e &optional (d nil d?))
  (if d? (setf (pos-unit e) d) (pos-unit e)))

;;; ------------------------------------------------------------------ state (PlayerState)

;;; The CFFI interface of 2013 declared PlayerState without its last field, ticks, which the
;;; C library writes: four bytes past the Lisp allocation (harmless in practice, malloc rounds
;;; up). The Lisp structure keeps the fields of the CFFI interface.

(defstruct (player-state (:constructor MidiNewPlayerState ()))
  "Player state: date (ms), tempo, time signature, position, state, synchronisation."
  (date 0) (tempo 0) (tsnum 0) (tsdenom 0) (tsclick 0) (tsquarter 0)
  (bar 0) (beat 0) (unit 0) (state kIdle) (syncin 0) (syncout 0))

(defun MidiFreePlayerState (state) (declare (ignore state)) (values))

(defun s-bar (e) (player-state-bar e))
(defun s-beat (e) (player-state-beat e))
(defun s-unit (e) (player-state-unit e))
(defun s-date (e) (player-state-date e))
(defun s-tempo (e) (player-state-tempo e))
(defun s-num (e) (player-state-tsnum e))
(defun s-denom (e) (player-state-tsdenom e))
(defun s-click (e) (player-state-tsclick e))
(defun s-quarter (e) (player-state-tsquarter e))
(defun s-state (e) (player-state-state e))
(defun s-syncin (e) (player-state-syncin e))
(defun s-syncout (e) (player-state-syncout e))

;;; ------------------------------------------------------------------ MidiFileInfos

(defstruct (mf-infos (:constructor MidiNewMidiFileInfos ()))
  "MidiFileInfos structure of the Player library."
  (format 0) (timedef 0) (clicks 0) (tracks 0))

(defun MidiFreeMidiFileInfos (info) (declare (ignore info)) (values))

(defun mf-format (e &optional (d nil d?))
  (if d? (setf (mf-infos-format e) d) (mf-infos-format e)))
(defun mf-timedef (e &optional (d nil d?))
  (if d? (setf (mf-infos-timedef e) d) (mf-infos-timedef e)))
(defun mf-clicks (e &optional (d nil d?))
  (if d? (setf (mf-infos-clicks e) d) (mf-infos-clicks e)))
(defun mf-tracks (e &optional (d nil d?))
  (if d? (setf (mf-infos-tracks e) d) (mf-infos-tracks e)))

;;; ------------------------------------------------------------------ tools

(defmacro with-player-lock (&body body)
  "Runs BODY holding the lock of the emulated MidiShare. Tasks and receive alarms already run
under it, in the clock process; taking the same (recursive) lock from the caller's process
keeps the player consistent without any lock order to respect."
  `(with-lock-held ,@body))

(defun u32 (x)
  "X modulo 2^32: the ULONG arithmetic of the library on i386."
  (ldb (byte 32 0) x))

;;; ------------------------------------------------------------------ player record

(defstruct (player-rec (:constructor %make-player-rec (refnum)))
  "One player (TPlayer), attached to its MidiShare application by MidiSetInfo."
  refnum
  (tpq +default-tpq+)
  ;; the score (TPlayerScore): events in order, dates in ticks; the first two are the initial
  ;; tempo and time signature, the last one the typeScoreEnd event
  (events (vector))
  (tempo-map nil)
  ;; running state (TRunningState)
  (state kIdle)
  ;; synchroniser (TPlayerSynchroniserInt): offset in ms, current position when not running
  (offset 0)
  (pos-ticks 0)
  ;; tick player (TTickPlayer): index of the next event to play, current task
  (index 0)
  (play-task nil)
  ;; chaser (TChaserIterator): index and date reached, state tables
  (chase-index 0)
  (chase-date 0)
  (keyon-table (make-array 256 :initial-element nil))
  (ctrl-table (make-array 256 :initial-element nil))
  (keypress-table (make-array 256 :initial-element nil))
  (prog-table (make-array 256 :initial-element nil))
  (chanpress-table (make-array 256 :initial-element nil))
  (pitchwheel-table (make-array 256 :initial-element nil))
  ;; track table (TTrackTable)
  (mute (make-array kMaxTrack :initial-element kMuteOff))
  (solo (make-array kMaxTrack :initial-element kSoloOff))
  (solo-count 0))

(defun find-player (refnum)
  "The player of application REFNUM, or NIL."
  (let ((p (MidiGetInfo refnum)))
    (and (player-rec-p p) p)))

(defun track-num (e) "TrackNum: the track of a score event is its refnum." (ev-refnum e))

;;; ------------------------------------------------------------------ tempo (TTempoConverter)

;;; The tempo map is a list of segments #(tick date-10µs tempo-10µs), the last one first.
;;; TTempoConverter starts at kDefaultTempo and changes only when a tempo event brings a
;;; different non-null value (tempo / 10, integer division).

(defun ticks->10us (segment ticks tpq)
  "ConvertTickToMicroSec within SEGMENT (TTempoConverter), in units of 10 µs."
  (let* ((tick0 (aref segment 0)) (date0 (aref segment 1)) (tempo (aref segment 2))
         (per (floor tempo tpq)) (rem (mod tempo tpq)))
    (if (>= ticks tick0)
        (let ((d (u32 (- ticks tick0))))
          (u32 (+ date0 (u32 (* d per)) (floor (u32 (* d rem)) tpq))))
        (let ((d (u32 (- tick0 ticks))))
          (u32 (- date0 (u32 (* d per)) (floor (u32 (* d rem)) tpq)))))))

(defun build-tempo-map (events tpq)
  "Tempo segments of the score EVENTS, as TTempoConverter::Update builds them."
  (let ((map (list (vector 0 0 +default-tempo+))))
    (loop for e across events
          when (= (ev-type e) typeTempo)
            do (let ((new (floor (tempo e) 10)))
                 (when (and (> new 0) (/= new (aref (first map) 2)))
                   (push (vector (ev-date e) (ticks->10us (first map) (ev-date e) tpq) new) map))))
    map))

(defun tick->10us (player ticks)
  "Date of TICKS in units of 10 µs from the start of the score."
  (let ((segment (find-if (lambda (s) (<= (aref s 0) ticks)) (player-rec-tempo-map player))))
    (ticks->10us segment ticks (player-rec-tpq player))))

(defun tick->ms (player ticks)
  "ConvertTickToMs: date of TICKS in ms from the start of the score."
  (floor (tick->10us player ticks) 100))

(defun ms->tick (player ms)
  "ConvertMsToTick (TTempoConverter::ConvertMicroSecToTick, double arithmetic of macOS)."
  (let* ((d10 (* ms 100))
         (segment (find-if (lambda (s) (<= (aref s 1) d10)) (player-rec-tempo-map player)))
         (tempo (aref segment 2)))
    (+ (aref segment 0)
       (if (zerop tempo)
           1
           (values (truncate (/ (* (coerce (- d10 (aref segment 1)) 'double-float)
                                   (coerce (player-rec-tpq player) 'double-float))
                                (coerce tempo 'double-float))))))))

(defun tempo-at (player ticks)
  "Tempo in µs per quarter in force at TICKS (TTempoConverter::GetTempo)."
  (* 10 (aref (find-if (lambda (s) (<= (aref s 0) ticks)) (player-rec-tempo-map player)) 2)))

;;; ------------------------------------------------------------------ bars (TTimeConverter)

(defun time-signatures (player)
  "Time signature segments (tick num denom clocks n32 last-pos), as TTimeConverter::Update
builds them from the time signature events of the score, the first one first."
  (let* ((tpq (player-rec-tpq player))
         (segments (list (list 0 +default-num+ +default-denom+ 0 0 (list 0 0 0)
                               +default-bar+ tpq))))
    (loop for e across (player-rec-events player)
          when (= (ev-type e) typeTimeSign)
            do (let* ((date (ev-date e))
                      (last (ticks->bbu-in segments date))
                      (num (tsnum e)) (denom (tsdenom e))
                      (beat (let ((r (- denom 2))) (if (< r 0) (ash tpq (- r)) (ash tpq (- r))))))
                 (when (or (zerop num) (zerop beat))
                   (setf num +default-num+ denom +default-denom+ beat tpq))
                 (push (list date num denom (tsclick e) (tsquarter e) last num beat) segments)))
    (nreverse segments)))

(defun ticks->bbu-in (segments ticks)
  "ConvertTickToBBU with the time signature segments SEGMENTS (the last one first or not)."
  (let* ((seg (reduce (lambda (a b) (if (and (<= (first b) ticks) (>= (first b) (first a))) b a))
                      segments))
         (tick0 (first seg)) (last (sixth seg))
         (beats-per-bar (seventh seg)) (ticks-per-beat (eighth seg))
         (ticks-per-bar (* beats-per-bar ticks-per-beat))
         (n (- ticks tick0)))
    (destructuring-bind (bar0 beat0 unit0) last
      ;; TTime::ConvertTicksToBBUInBar, then TTime::Add
      (let* ((bar (floor n ticks-per-bar)) (rest (mod n ticks-per-bar))
             (beat (floor rest ticks-per-beat)) (unit (mod rest ticks-per-beat))
             (u (+ unit0 unit)) (b (+ beat0 beat (floor u ticks-per-beat))))
        (list (+ bar0 bar (floor b beats-per-bar)) (mod b beats-per-bar) (mod u ticks-per-beat))))))

(defun bbu->ticks (player bar beat unit)
  "ConvertBBUToTick for a position counted from 0 (TTimeConverter)."
  (let* ((segments (time-signatures player))
         (seg (car (last segments))))
    (destructuring-bind (bar0 beat0 unit0) (sixth seg)
      (+ (first seg)
         (* (- bar bar0) (seventh seg) (eighth seg))
         (* (- beat beat0) (eighth seg))
         (- unit unit0)))))

(defun fill-state (player state ticks)
  "TScoreState::FillState: date, position and time signature at TICKS."
  (let* ((segments (time-signatures player))
         (bbu (ticks->bbu-in segments ticks))
         (seg (reduce (lambda (a b) (if (<= (first b) ticks) b a)) segments)))
    (setf (player-state-date state) (tick->ms player ticks)
          (player-state-bar state) (1+ (first bbu))
          (player-state-beat state) (1+ (second bbu))
          (player-state-unit state) (third bbu)
          (player-state-tsnum state) (second seg)
          (player-state-tsdenom state) (third seg)
          (player-state-tsclick state) (fourth seg)
          (player-state-tsquarter state) (fifth seg))
    state))

;;; ------------------------------------------------------------------ building the score

(defun note-to-keyon (seq)
  "UMidi::TrsfNoteToKeyOn: each note becomes a key-on, followed in SEQ by a key-off of velocity
64 at date + duration (unsigned short), placed before the first event of later or equal date."
  (loop for e = (seq-first seq) then (ev-link e)
        while e
        do (when (= (ev-type e) typeNote)
             (let ((off (MidiCopyEv e)))
               (setf (ev-type off) typeKeyOff)
               (vel off 64)
               (setf (ev-date off) (u32 (+ (ev-date e) (MidiGetField e 2))))
               (loop for ei = e then n
                     for n = (ev-link ei)
                     do (when (or (null n) (<= (ev-date off) (ev-date n)))
                          (setf (ev-link ei) off
                                (ev-link off) n)
                          (unless n (setf (seq-last seq) off))
                          (return))))
             (setf (ev-type e) typeKeyOn)))
  seq)

(defun remove-from-seq (seq e)
  "UMidi::RemoveEv: unlinks E from SEQ."
  (loop for prev = nil then cur
        for cur = (seq-first seq) then (ev-link cur)
        while cur
        do (when (eq cur e)
             (if prev (setf (ev-link prev) (ev-link cur)) (setf (seq-first seq) (ev-link cur)))
             (unless (ev-link cur) (setf (seq-last seq) prev))
             (return))))

(defun first-at-zero (seq type)
  "UMidi::CheckEvType: the first event of TYPE among the leading events of date 0."
  (loop for e = (seq-first seq) then (ev-link e)
        while (and e (zerop (ev-date e)))
        when (= (ev-type e) type) return e))

(defun build-score (seq)
  "TPlayerScore::SetAllTrack after UMidi::BuildAllTrack: the vector of score events."
  (note-to-keyon seq)
  ;; DelEndTrack
  (loop for e = (seq-first seq) then (ev-link e)
        while e
        when (= (ev-type e) typeEndTrack) do (remove-from-seq seq e))
  (let ((tempo (MidiNewEv typeTempo))
        (sign (MidiNewEv typeTimeSign))
        (end (MidiNewEv +type-score-end+))
        (e1 (first-at-zero seq typeTempo))
        (e2 (first-at-zero seq typeTimeSign)))
    (setf (ev-date tempo) 0 (ev-date sign) 0 (ev-date end) +end-score-offset+)
    (dolist (e (list tempo sign end)) (setf (ev-refnum e) +tempo-map-track+))
    (tempo tempo +default-tempo-ev+)
    (tsnum sign +default-num+) (tsdenom sign +default-denom+) (tsclick sign 0) (tsquarter sign 0)
    (when e1
      (tempo tempo (tempo e1))
      (remove-from-seq seq e1))
    (when e2
      (tsnum sign (tsnum e2)) (tsdenom sign (tsdenom e2))
      (tsclick sign (tsclick e2)) (tsquarter sign (tsquarter e2))
      (remove-from-seq seq e2))
    ;; InsertEventsAtEnd: each event goes before the end, which moves to its date + 10
    (let ((events (list sign tempo)))
      (loop for e = (seq-first seq) then next
            for next = (and e (ev-link e))
            while e
            do (setf (ev-link e) nil)
               (push e events)
               (setf (ev-date end) (u32 (+ (ev-date e) +end-score-offset+))))
      (push end events)
      (coerce (nreverse events) 'vector))))

;;; ------------------------------------------------------------------ track table

(defun on-track-p (player track)
  "TTrackTable::IsOnTrack."
  (if (> (player-rec-solo-count player) 0)
      (= (aref (player-rec-solo player) track) kSoloOn)
      (= (aref (player-rec-mute player) track) kMuteOff)))

(defun send-copy (player e date)
  "TMidiPlayer::CopyAndUseEvent: a private event is always sent, another one if its track
plays."
  (when (or (<= typePrivate (ev-type e) 127) (on-track-p player (track-num e)))
    (MidiSendAt (player-rec-refnum player) (MidiCopyEv e) date)))

(defun send-event (player e date)
  "TMidiPlayer::UseEvent: sends E itself, under the same condition."
  (when (or (<= typePrivate (ev-type e) 127) (on-track-p player (track-num e)))
    (MidiSendAt (player-rec-refnum player) e date)))

;;; ------------------------------------------------------------------ chaser

;;; THashTable: 256 lines of events, the last inserted first. HashCode is written
;;; ((h) & 0x0F) + ((c) & 0x0F << 4): the shift binds first, so the channel term is c & 0xF0,
;;; always 0 for a channel; the line is the refnum (track) modulo 16. SIC.

(defun hash-line (e) (+ (logand (ev-refnum e) #x0f) (logand (ev-chan e) #xf0)))

(defun match-event (a b)
  "MatchEvent: same pitch, refnum, channel and port."
  (and (= (pitch a) (pitch b)) (= (ev-refnum a) (ev-refnum b))
       (= (ev-chan a) (ev-chan b)) (= (ev-port a) (ev-port b))))

(defun match-event-1 (a b)
  "MatchEvent1: same refnum, channel and port."
  (and (= (ev-refnum a) (ev-refnum b)) (= (ev-chan a) (ev-chan b)) (= (ev-port a) (ev-port b))))

(defun table-insert (table e)
  "THashTable::InsertEvent: inserts a copy of E at the head of its line."
  (push (MidiCopyEv e) (aref table (hash-line e))))

(defun table-find (table e test)
  "THashTable::GetEvent (MATCH-EVENT) or GetEvent1 (MATCH-EVENT-1)."
  (find-if (lambda (x) (funcall test x e)) (aref table (hash-line e))))

(defun table-remove (table e)
  "THashTable::RemoveEvent: removes the first event of the line that matches E."
  (let* ((line (hash-line e))
         (x (find-if (lambda (x) (match-event x e)) (aref table line))))
    (when x (setf (aref table line) (remove x (aref table line) :count 1 :test #'eq)))))

(defun chase-visit (player e)
  "TChaserVisitor::Visite, forward."
  (let ((type (ev-type e)))
    (cond ((= type typeKeyOn)
           (if (zerop (vel e))
               (table-remove (player-rec-keyon-table player) e)
               (table-insert (player-rec-keyon-table player) e)))
          ((= type typeKeyOff) (table-remove (player-rec-keyon-table player) e))
          ((member type (list typeKeyPress typeCtrlChange))
           (let* ((table (if (= type typeKeyPress) (player-rec-keypress-table player)
                             (player-rec-ctrl-table player)))
                  (cur (table-find table e #'match-event)))
             (if cur (MidiSetField cur 1 (MidiGetField e 1)) (table-insert table e))))
          ((member type (list typeProgChange typeChanPress))
           (let* ((table (if (= type typeProgChange) (player-rec-prog-table player)
                             (player-rec-chanpress-table player)))
                  (cur (table-find table e #'match-event-1)))
             (if cur (MidiSetField cur 0 (MidiGetField e 0)) (table-insert table e))))
          ((= type typePitchWheel)
           (let* ((table (player-rec-pitchwheel-table player))
                  (cur (table-find table e #'match-event-1)))
             (if cur
                 (progn (MidiSetField cur 0 (MidiGetField e 0)) (MidiSetField cur 1 (MidiGetField e 1)))
                 (table-insert table e)))))))

(defun chase-init (player)
  "TChaserIterator::Init."
  (dolist (table (list (player-rec-keyon-table player) (player-rec-ctrl-table player)
                       (player-rec-keypress-table player) (player-rec-prog-table player)
                       (player-rec-chanpress-table player) (player-rec-pitchwheel-table player)))
    (fill table nil))
  (setf (player-rec-chase-index player) 0
        (player-rec-chase-date player) 0))

(defun chase-to (player ticks)
  "TChaserIterator::SetPosTicks: visits the events of date < TICKS."
  (when (< ticks (player-rec-chase-date player)) (chase-init player))
  (let ((events (player-rec-events player)))
    (loop for i from (player-rec-chase-index player) below (1- (length events))
          for e = (aref events i)
          while (< (ev-date e) ticks)
          do (chase-visit player e)
             (setf (player-rec-chase-index player) (1+ i))))
  (setf (player-rec-chase-date player) ticks))

(defun chase-off (player ticks)
  "TChaserIterator::ChaseOff: key-off (velocity 64) for each held key-on, sustain pedal back
to 0, sent now."
  (chase-to player ticks)
  (let ((now (MidiGetTime)))
    (loop for line across (player-rec-keyon-table player)
          do (dolist (on line)
               (let ((off (MidiCopyEv on)))
                 (setf (ev-type off) typeKeyOff)
                 (vel off 64)
                 (send-event player off now))))
    (loop for line across (player-rec-ctrl-table player)
          do (dolist (c line)
               (when (and (= (MidiGetField c 0) 64) (= (MidiGetField c 1) 127))
                 (let ((e (MidiCopyEv c)))
                   (MidiSetField e 1 0)
                   (send-event player e now)))))))

(defun chase-on (player ticks)
  "TChaserIterator::ChaseOn: sends again the controllers, key pressures, programs, channel
pressures and pitch bends in force at TICKS (not the key-ons)."
  (chase-to player ticks)
  (let ((now (MidiGetTime)))
    (dolist (table (list (player-rec-ctrl-table player) (player-rec-keypress-table player)
                         (player-rec-prog-table player) (player-rec-chanpress-table player)
                         (player-rec-pitchwheel-table player)))
      (loop for line across table
            do (dolist (e line) (send-event player (MidiCopyEv e) now))))))

;;; ------------------------------------------------------------------ playing

(defun next-index-at (player ticks)
  "TScoreIterator::SetPosTicks: index of the first event of date >= TICKS (or of the end)."
  (let ((events (player-rec-events player)))
    (or (position-if (lambda (e) (>= (ev-date e) ticks)) events :end (1- (length events)))
        (1- (length events)))))

(defun schedule-slice (player)
  "TScheduler::ScheduleTickTask for the play task, at the date of the next event."
  (let ((ticks (ev-date (aref (player-rec-events player) (player-rec-index player)))))
    (setf (player-rec-play-task player)
          (MidiTask #'play-slice-task (+ (player-rec-offset player) (tick->ms player ticks))
                    (player-rec-refnum player) player nil nil))))

(defun play-slice-task (date refnum player a2 a3)
  "TPlayTask::Execute, then TTickPlayer::PlaySlice: sends the events of the current date, at
DATE, and schedules the next date; at the end, sends the typeScoreEnd event only."
  (declare (ignore refnum a2 a3))
  (setf (player-rec-play-task player) nil)
  (when (= (player-rec-state player) kPlaying)
    (let* ((events (player-rec-events player))
           (last (1- (length events)))
           (i (player-rec-index player)))
      (if (= i last)
          (send-copy player (aref events last) date)
          (let ((ticks (ev-date (aref events i))))
            (loop while (and (< i last) (= (ev-date (aref events i)) ticks))
                  do (send-copy player (aref events i) date)
                     (incf i))
            (setf (player-rec-index player) i)
            (schedule-slice player))))))

(defun forget-play-task (player)
  "TTickPlayer::Stop: forgets the pending play task."
  (let ((task (player-rec-play-task player)))
    (when task (MidiForgetTask task))
    (setf (player-rec-play-task player) nil)))

(defun current-ticks (player)
  "TPlayerSynchroniserInt::GetPosTicks."
  (when (= (player-rec-state player) kPlaying)
    (setf (player-rec-pos-ticks player)
          (ms->tick player (- (MidiGetTime) (player-rec-offset player)))))
  (player-rec-pos-ticks player))

(defun %stop (player chase)
  "TSyncInPlayer::Stop (CHASE true) or Pause (CHASE false)."
  ;; TPlayerSynchroniserInt::Stop
  (current-ticks player)
  (setf (player-rec-state player) kIdle)
  ;; TTickPlayer::Stop, then the chase at the position of the tick player
  (forget-play-task player)
  (when chase
    (chase-off player (ev-date (aref (player-rec-events player) (player-rec-index player))))))

(defun %start (player)
  "TSyncInPlayer::Start."
  (chase-init player)
  (setf (player-rec-index player) 0
        (player-rec-pos-ticks player) 0
        (player-rec-state player) kPlaying
        (player-rec-offset player) (MidiGetTime))
  (schedule-slice player))

(defun %cont (player)
  "TSyncInPlayer::Cont: from the current position, after ChaseOn."
  (let ((ticks (current-ticks player)))
    (chase-on player ticks)
    (setf (player-rec-state player) kPlaying
          (player-rec-pos-ticks player) ticks
          (player-rec-offset player) (- (MidiGetTime) (tick->ms player ticks))
          (player-rec-index player) (next-index-at player ticks))
    (schedule-slice player)))

(defun %set-pos-ticks (player ticks)
  "TRunningPlayer::SetPosTicks."
  (flet ((set-pos ()
           (setf (player-rec-pos-ticks player) ticks
                 (player-rec-index player) (next-index-at player ticks))))
    (if (= (player-rec-state player) kPlaying)
        (progn (%stop player t) (set-pos) (%cont player))
        (set-pos))))

(defun player-receive-alarm (refnum)
  "TPlayer::ReceiveAlarm: the typeScoreEnd event that comes back stops the player
(TEventReceiver::ReceiveStop). Recording is not emulated: other events are dropped."
  (let ((player (find-player refnum)))
    (loop for e = (MidiGetEv refnum)
          while e
          do (when (and player (= (ev-type e) +type-score-end+)
                        (member (player-rec-state player) (list kPlaying kPause kWaiting)))
               (%stop player t)))))

;;; ------------------------------------------------------------------ entry points (Player.cpp)

(defun Version ()
  "Version of the Player library: 214 (kVersion)."
  +player-version+)

(defun OpenPlayer (name)
  "TPlayer::Open: opens the MidiShare application NAME, all events accepted, with an empty
score at 500 ticks per quarter. Returns its refnum, or PLAYERerrAppl."
  (let ((ref (MidiOpen name)))
    (if (or (null ref) (< ref 1))
        PLAYERerrAppl
        (let ((player (%make-player-rec ref))
              (filter (MidiNewFilter)))
          (dotimes (i 256) (MidiAcceptType filter i 1) (MidiAcceptPort filter i 1))
          (dotimes (i 16) (MidiAcceptChan filter i 1))
          (MidiSetFilter ref filter)
          (MidiSetInfo ref player)
          (MidiSetRcvAlarm ref #'player-receive-alarm)
          (SetAllTrackPlayer ref (MidiNewSeq) +default-tpq+)
          ref))))

(defun ClosePlayer (refnum)
  "TPlayer::Close: stops the player, then closes its application."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (when (member (player-rec-state player) (list kPlaying kPause kWaiting))
          (%stop player t)))
      (MidiSetRcvAlarm refnum nil)
      (MidiClose refnum))
    (values)))

(defun StartPlayer (refnum)
  "TRunningPlayer::Start: stops (with chase), then plays from the beginning."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (when (member (player-rec-state player) (list kPlaying kPause kWaiting))
          (%stop player t))
        (%start player)))
    (values)))

(defun StopPlayer (refnum)
  "TRunningPlayer::Stop: stops and chases, if playing, paused or waiting."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (when (member (player-rec-state player) (list kPlaying kPause kWaiting))
          (%stop player t))))
    (values)))

(defun PausePlayer (refnum)
  "TRunningPlayer::Pause: stops without chase; the state becomes kPause."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (when (member (player-rec-state player) (list kPlaying kIdle kWaiting))
          (%stop player nil)
          (setf (player-rec-state player) kPause))))
    (values)))

(defun ContPlayer (refnum)
  "TRunningPlayer::Cont: continues from the current position, if idle or paused."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (when (member (player-rec-state player) (list kIdle kPause))
          (%cont player))))
    (values)))

(defun SetPosBBUPlayer (refnum pos)
  "TPlayer::SetPosBBU: position in bar, beat and unit, the first bar and beat being 1."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (%set-pos-ticks player (max 0 (bbu->ticks player (1- (p-bar pos)) (1- (p-beat pos))
                                                  (p-unit pos))))))
    (values)))

(defun SetPosMsPlayer (refnum date-ms)
  "TGenericPlayer::SetPosMs: position in milliseconds."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock (%set-pos-ticks player (ms->tick player (max 0 date-ms)))))
    (values)))

(defun GetStatePlayer (refnum state)
  "TPlayer::GetState: date, position, time signature at the current position, tempo, state."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (let ((ticks (current-ticks player)))
          (fill-state player state ticks)
          (setf (player-state-tempo state) (tempo-at player ticks)
                (player-state-syncin state) kInternalSync
                (player-state-syncout state) kNoSyncOut
                (player-state-state state) (player-rec-state player)))))
    (values)))

(defun GetEndScorePlayer (refnum state)
  "TPlayer::GetEndScore: date, position and time signature of the end of the score (the
typeScoreEnd event, 10 ticks after the last event)."
  (let ((player (find-player refnum)))
    (when player
      (with-player-lock
        (let ((events (player-rec-events player)))
          (fill-state player state (ev-date (aref events (1- (length events))))))))
    (values)))

(defun SetAllTrackPlayer (refnum seq tpq)
  "TPlayer::SetAllTrack: SEQ becomes the score, at TPQ ticks per quarter. Refused
(PLAYERerrSequencer) if the player is not idle or TPQ is not positive: the previous score
stays. The events of SEQ belong to the player afterwards."
  (let ((player (find-player refnum)))
    (cond ((null player) PLAYERerrAppl)
          (t (with-player-lock
               (if (or (/= (player-rec-state player) kIdle) (<= tpq 0))
                   (progn (incf *refused-scores*) PLAYERerrSequencer)
                   (let ((events (build-score seq)))
                     ;; a new player (TPlayerFactory), track table cleared (DefaultState)
                     (setf (player-rec-tpq player) tpq
                           (player-rec-events player) events
                           (player-rec-tempo-map player) (build-tempo-map events tpq)
                           (player-rec-index player) 0
                           (player-rec-pos-ticks player) 0
                           (player-rec-offset player) 0
                           (player-rec-solo-count player) 0)
                     (fill (player-rec-mute player) kMuteOff)
                     (fill (player-rec-solo player) kSoloOff)
                     (chase-init player)
                     PLAYERnoErr)))))))

(defun SetParamPlayer (refnum track param value)
  "TPlayer::SetParam: mute (kMute) or solo (kSolo) of a track; while playing, the player stops
and continues around the change."
  (let ((player (find-player refnum)))
    (when (and player (< -1 track kMaxTrack))
      (with-player-lock
        (flet ((set-param ()
                 (let ((table (cond ((= param kMute) (player-rec-mute player))
                                    ((= param kSolo) (player-rec-solo player)))))
                   (when (and table (/= (aref table track) value))
                     (setf (aref table track) value)
                     (when (= param kSolo)
                       (if (= value kSoloOn)
                           (incf (player-rec-solo-count player))
                           (decf (player-rec-solo-count player))))))))
          (if (= (player-rec-state player) kPlaying)
              (progn (%stop player t) (set-param) (%cont player))
              (set-param)))))
    (values)))

(defun GetParamPlayer (refnum track param)
  "TPlayer::GetParam: -1 for an invalid track or parameter."
  (let ((player (find-player refnum)))
    (cond ((or (null player) (not (< -1 track kMaxTrack))) -1)
          ((= param kMute) (aref (player-rec-mute player) track))
          ((= param kSolo) (aref (player-rec-solo player) track))
          (t -1))))

;;; ------------------------------------------------------------------ not emulated

(to-emulate "hors du lecteur de Gerland : enregistrement, boucles, synchronisation, pas à pas"
  SetRecordModePlayer RecordPlayer SetRecordFilterPlayer
  SetLoopPlayer SetLoopStartBBUPlayer SetLoopEndBBUPlayer SetLoopStartMsPlayer
  SetLoopEndMsPlayer SetSynchroInPlayer SetSynchroOutPlayer SetSMPTEOffsetPlayer
  SetTempoPlayer ForwardStepPlayer BackwardStepPlayer
  GetAllTrackPlayer GetTrackPlayer SetTrackPlayer InsertAllTrackPlayer InsertTrackPlayer)

(to-emulate "fichiers MIDI, hors du plan"
  MidiFileSave MidiFileLoad)

(defun open-player (name)
  (OpenPlayer name))

(defun midi-file-load (name seq info)
  (MidiFileLoad name seq info))

(defun midi-file-save (name seq info)
  (MidiFileSave name seq info))

;;; ------------------------------------------------------------------ exports (original)

(eval-when (:load-toplevel :execute)
  (export '(kIdle kPause kRecording kPlaying kWaiting kMaxTrack
            kMuteOn kMuteOff kSoloOn kSoloOff kMute kSolo
            kNoTrack kEraseMode kMixMode kLoopOn kLoopOff kStepPlay
            kStepMute kInternalSync kClockSync kSMPTESync
            kExternalSync kNoSyncOut kClockSyncOut midifile0
            midifile1 midifile2 TicksPerQuarterNote Smpte24 Smpte25
            Smpte29 Smpte30 noErr ErrOpen ErrRead ErrWrite ErrVol
            ErrGetInfo ErrSetInfo ErrMidiFileFormat PLAYERnoErr
            PLAYERerrAppl PLAYERerrEvent PLAYERerrMemory
            PLAYERerrSequencer player-framework p-bar p-beat p-unit
            s-bar s-beat s-unit s-date s-tempo s-num s-denom
            s-click s-quarter s-state s-syncin s-syncout mf-format
            mf-timedef mf-clicks mf-tracks OpenPlayer ClosePlayer
            open-player StartPlayer ContPlayer StopPlayer
            PausePlayer SetRecordModePlayer RecordPlayer
            SetRecordFilterPlayer SetPosBBUPlayer SetPosMsPlayer
            SetLoopPlayer SetLoopStartBBUPlayer SetLoopEndBBUPlayer
            SetLoopStartMsPlayer SetLoopEndMsPlayer SetSynchroInPlayer
            SetSynchroOutPlayer SetSMPTEOffsetPlayer SetTempoPlayer
            GetStatePlayer GetEndScorePlayer ForwardStepPlayer
            BackwardStepPlayer GetAllTrackPlayer GetTrackPlayer
            SetTrackPlayer SetAllTrackPlayer SetParamPlayer
            InsertAllTrackPlayer InsertTrackPlayer MidiFileSave
            MidiFileLoad
            midi-file-save midi-file-load
            MidiNewMidiFileInfos MidiFreeMidiFileInfos
            MidiNewPlayerState MidiFreePlayerState MidiNewPos
            MidiFreePos Version)
	        :midishare)
  (pushnew :midishare-player *features*)
  )
