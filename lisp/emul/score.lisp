;;;; -*- coding: utf-8 -*-
;;;; Emulation of CLCE.framework (S… functions): replaces 2-CLCE/4-Midi-Score-Interface.lisp.
;;;;
;;;; Translation into Lisp, function by function, of the C reconstructed from the i386 binary of
;;;; 17 October 2011 (lisp/reference/clce-framework/Score.c, whose README describes each
;;;; function). Nothing is corrected: the anomalies of the binary, marked SIC in the C, are
;;;; marked SIC here too. The track functions (Trk…) are not translated: no loaded file calls
;;;; them.
;;;;
;;;; A score is a "zipper" cursor: PREV starts the list, chained backwards by link, of the
;;;; events before the cursor; NEXT the list, in order, of the events after it; POS counts the
;;;; events before the cursor; DATE is the current date, which the elementary steps do not
;;;; update.
;;;;
;;;; Integers. The long arguments come from Lisp as in 2011 through the CFFI interface:
;;;; truncated to signed 32 bits, except most-positive-fixnum, which 5-Midi-Score.lisp passes
;;;; for "no limit": here it has its 32-bit LispWorks value of 2011, 536,870,911. Dates are
;;;; unsigned 32-bit integers, and their sums are computed modulo 2^32.
;;;;
;;;; Pointers. The null score is NIL; the functions that made the binary crash on it signal a
;;;; Lisp error here. The C sometimes treats the address of a pointer field as a fake event of
;;;; which only link matters (&s->next): we use a fresh cell (date 0, type 0, refnum 255),
;;;; whose link is copied back at the end. This fake event is what the selection receives on
;;;; the first round of SCut (uncertain passage of the README: its fields were undetermined in
;;;; 2011).
;;;;
;;;; Callbacks. A selection is a function of (event) that returns an integer, of which only the
;;;; low byte counts (the binary tests %al), or NIL for "all events". A selection that does not
;;;; return an integer (c-select-int returns (values) after an error) counts as 0: the binary
;;;; then read an undetermined byte. A transformation is a function of (event), or NIL.
;;;;
;;;; Sorting (SSort). The binary sorts on the byte-swapped date when it runs on i386 (Intel
;;;; Mac), correctly on ppc. *i386-sort* chooses; i386 by default, the Gerland machine in 2013
;;;; most likely being an Intel Mac (uncertain passage of the README).

(in-package :animots)

;;; ------------------------------------------------------------------ tools

(defconstant +fixnum-2011+ 536870911
  "most-positive-fixnum of 32-bit LispWorks in 2011 (2^29 - 1).")

(defun c-long (x)
  "X passed to a long parameter of the framework through the 2011 CFFI interface."
  (if (>= x most-positive-fixnum)
      +fixnum-2011+
      (midishare::s32 (ldb (byte 32 0) x))))

(defun u32 (x)
  "X modulo 2^32 (i386 unsigned long)."
  (ldb (byte 32 0) x))

(defmacro link-of (e) "The link of event E." `(midishare::ev-link ,e))
(defmacro date-of (e) "The date of event E." `(midishare::ev-date ,e))

(defun fake-event (link)
  "Dummy event standing for the address of a pointer field, with link LINK."
  (let ((e (midishare::%new-ev 0)))
    (setf (midishare::ev-link e) link)
    e))

(defun select-byte (sel e)
  "Result of selection SEL for E: low byte of the integer returned (0 to 255)."
  (let ((r (funcall sel e)))
    (if (integerp r) (logand r #xff) 0)))

(defun selected-p (sel e)
  "True if E is selected: no selection, or a non-zero selection."
  (or (null sel) (/= 0 (select-byte sel e))))

(defvar *i386-sort* t
  "True: SSort sorts like the i386 slice of the binary (byte-swapped date). False: like the
ppc slice (correct sort).")

;;; ------------------------------------------------------------------ score

(defstruct (score-rec (:constructor %new-score-rec ()) (:copier nil))
  "Score of CLCE.framework (ScoreRec)."
  (pos 0)
  (date 0)
  (prev nil)
  (next nil))

(defmethod print-object ((s score-rec) stream)
  (print-unreadable-object (s stream)
    (format stream "partition pos ~D date ~D" (score-rec-pos s) (score-rec-date s))))

(defun step-forward (s)
  "Moves next before the cursor (StepForward). Does not touch the current date."
  (let ((e (score-rec-next s)))
    (setf (score-rec-next s) (link-of e)
          (link-of e) (score-rec-prev s)
          (score-rec-prev s) e)
    (incf (score-rec-pos s))))

(defun step-backward (s)
  "Moves prev after the cursor (StepBackward). Does not touch the current date."
  (let ((e (score-rec-prev s)))
    (setf (score-rec-prev s) (link-of e)
          (link-of e) (score-rec-next s)
          (score-rec-next s) e)
    (decf (score-rec-pos s))))

;;; ------------------------------------------------------------------ creation and destruction

(defun SNew ()
  "0x30b4: empty score, cursor at the beginning, date 0."
  (%new-score-rec))

(defun SClearAll (s)
  "0x2e84: frees all the events, resets the score to empty."
  (setf (score-rec-prev s) nil
        (score-rec-next s) nil
        (score-rec-pos s) 0
        (score-rec-date s) 0)
  (values))

(defun SFree (s)
  "0x3095: SClearAll, then frees the score."
  (SClearAll s))

;;; ------------------------------------------------------------------ information

(defun SCurDate (s) "0x2a51: current date." (midishare::s32 (score-rec-date s)))
(defun SPrevPos (s) "0x2a5c: number of events before the cursor." (score-rec-pos s))
(defun SNextPos (s) "0x2a66: position of the next event." (1+ (score-rec-pos s)))
(defun SPrevEv (s) "0x2a71: previous event." (score-rec-prev s))
(defun SNextEv (s) "0x2a7c: next event." (score-rec-next s))

(defun SSize (s sel dur len)
  "0x2a87: number of selected events after the cursor, with date < current date + dur, at most
len. Moves nothing."
  (let ((dur (c-long dur)) (len (c-long len)) (n 0))
    (if (or (null s) (<= dur 0) (<= len 0))
        0
        (let ((limit (u32 (+ dur (score-rec-date s)))))
          (loop for e = (score-rec-next s) then (link-of e)
                while (and e (< (date-of e) limit) (< n len))
                do (when (selected-p sel e) (incf n)))
          n))))

(defun SDuration (s sel dur len full)
  "0x2ae1: duration of the segment from the current date. Without FULL (0), offset of the LAST
selected event; with FULL, maximum of the ends (date, plus the duration read as unsigned on 16
bits for a note)."
  (let ((dur (c-long dur)) (len (c-long len)) (full (c-long full)) (n 0) (d 0))
    (if (or (null s) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (score-rec-date s))
               (limit (u32 (+ dur d0))))
          (loop for e = (score-rec-next s) then (link-of e)
                while (and e (< (date-of e) limit) (< n len))
                do (when (selected-p sel e)
                     (incf n)
                     (let ((tt (date-of e)))
                       (if (/= full 0)
                           (progn
                             (when (= (midishare::ev-type e) typeNote)
                               (setf tt (u32 (+ tt (ldb (byte 16 0) (midishare::info-16 e 1))))))
                             (let ((gap (midishare::s32 (u32 (- tt d0)))))
                               (when (< d gap) (setf d gap))))
                           (setf d (midishare::s32 (u32 (- tt d0))))))))
          d))))

;;; ------------------------------------------------------------------ moves

(defun SGoBeginDate (s date)
  "0x2c30: cursor before the first event with date >= date (bounded at 0); current date =
date. Moves backward OR forward, never both. Returns the date."
  (let* ((date (c-long date))
         (d (if (< date 0) 0 date))
         (e (score-rec-prev s)))
    (if (and e (>= (date-of e) d))
        (loop do (step-backward s)
              while (and (score-rec-prev s) (>= (date-of (score-rec-prev s)) d)))
        (loop while (and (score-rec-next s) (< (date-of (score-rec-next s)) d))
              do (step-forward s)))
    (setf (score-rec-date s) d)
    d))

(defun SGoEndDate (s date)
  "0x2ce4: cursor after the last event with date <= date (bounded at 0); current date = date.
Returns the date."
  (let* ((date (c-long date))
         (d (if (< date 0) 0 date))
         (e (score-rec-next s)))
    (if (and e (<= (date-of e) d))
        (loop do (step-forward s)
              while (and (score-rec-next s) (<= (date-of (score-rec-next s)) d)))
        (loop while (and (score-rec-prev s) (> (date-of (score-rec-prev s)) d))
              do (step-backward s)))
    (setf (score-rec-date s) d)
    d))

(defun date-after-move (s next-first)
  "Current date after a move by position: that of the next event, failing that of the
previous one (or the reverse if NEXT-FIRST is false), failing that 0."
  (let ((a (if next-first (score-rec-next s) (score-rec-prev s)))
        (b (if next-first (score-rec-prev s) (score-rec-next s))))
    (setf (score-rec-date s) (cond (a (date-of a)) (b (date-of b)) (t 0)))))

(defun SGoBeforePos (s sel pos)
  "0x2d41: without selection, cursor such that SNextPos = pos (bounded). With a selection: back
to the beginning, then forward before the (pos-1)-th selected event (sel is called at least
once if there is an event). Current date: next, else previous, else 0. Returns SNextPos."
  (let ((pos (c-long pos)))
    (if sel
        (let ((n (- pos 1)))
          (loop while (score-rec-prev s) do (step-backward s))
          (loop for e = (score-rec-next s)
                while e
                do (decf n (select-byte sel e))
                   (when (<= n 0) (return))
                   (step-forward s)))
        (let ((n (- (- pos 1) (score-rec-pos s))))
          (if (>= n 0)
              (loop while (score-rec-next s)
                    do (when (= (decf n) -1) (return))
                       (step-forward s))
              (loop while (score-rec-prev s)
                    do (when (= (incf n) 1) (return))
                       (step-backward s)))))
    (date-after-move s t)
    (1+ (score-rec-pos s))))

(defun SGoAfterPos (s pos)
  "0x2e0e: cursor such that SPrevPos = pos (bounded). Current date: previous, else next, else
0. Returns SNextPos."
  (let ((n (- (c-long pos) (score-rec-pos s))))
    (if (>= n 0)
        (loop while (score-rec-next s)
              do (when (= (decf n) -1) (return))
                 (step-forward s))
        (loop while (score-rec-prev s)
              do (when (= (incf n) 1) (return))
                 (step-backward s)))
    (date-after-move s nil)
    (1+ (score-rec-pos s))))

(defun SMoveAtDate (s sel len)
  "0x2c8d: moves forward over the events dated at the current date that are not selected (all
of them if sel is null), examining at most len of them. Returns SNextPos."
  (let ((d (score-rec-date s)) (len (c-long len)))
    (loop for e = (score-rec-next s)
          while (and e (= (date-of e) d) (/= (decf len) -1)
                     (or (null sel) (= 0 (select-byte sel e))))
          do (step-forward s))
    (1+ (score-rec-pos s))))

;;; ------------------------------------------------------------------ reading, writing

(defun SForwardRead (s)
  "0x2ba4: returns the next event and moves the cursor after it; current date = that of the
new next event, if there is one."
  (let ((e (score-rec-next s)))
    (when e
      (step-forward s)
      (when (score-rec-next s) (setf (score-rec-date s) (date-of (score-rec-next s)))))
    e))

(defun SBackwardRead (s)
  "0x2b77: returns the previous event and moves the cursor before it. SIC: current date = that
of the NEW PREVIOUS event, if there is one."
  (let ((e (score-rec-prev s)))
    (when e
      (step-backward s)
      (when (score-rec-prev s) (setf (score-rec-date s) (date-of (score-rec-prev s)))))
    e))

(defun SForwardWrite (s e)
  "0x2bd1: inserts E before the cursor, at the current date (its date is overwritten). Returns
SNextPos."
  (setf (date-of e) (score-rec-date s)
        (link-of e) (score-rec-prev s)
        (score-rec-prev s) e)
  (1+ (incf (score-rec-pos s))))

(defun SBackwardWrite (s e)
  "0x2bf4: inserts E after the cursor, at the current date. Returns SNextPos."
  (setf (date-of e) (score-rec-date s)
        (link-of e) (score-rec-next s)
        (score-rec-next s) e)
  (1+ (score-rec-pos s)))

(defun SRemoveEv (s)
  "0x2c10: removes the next event and returns it. SIC: its link is not reset to NIL. Current
date = that of the new next event, if there is one."
  (let ((e (score-rec-next s)))
    (when e
      (setf (score-rec-next s) (link-of e))
      (when (score-rec-next s) (setf (score-rec-date s) (date-of (score-rec-next s)))))
    e))

;;; ------------------------------------------------------------------ cut, copy, paste

(defun SCopy (s dst sel dur len)
  "0x3001: empties DST, then copies into it the selected events of the segment of S, dates
brought back relative to the current date of S. Returns the number of copies. SIC: DST is
emptied before S is read."
  (let ((dur (c-long dur)) (len (c-long len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((n 0)
               (head (progn (SClearAll dst) (fake-event nil)))
               (tail head)
               (d0 (score-rec-date s))
               (limit (u32 (+ dur d0))))
          (loop for e = (score-rec-next s) then (link-of e)
                while (and e (< (date-of e) limit) (< n len))
                do (when (selected-p sel e)
                     (let ((c (MidiCopyEv e)))
                       (when c
                         (incf n)
                         (setf (date-of c) (u32 (- (date-of c) d0))
                               (link-of tail) c
                               tail c)))))
          (setf (link-of tail) nil
                (score-rec-next dst) (link-of head))
          n))))

(defun SCut (s dst sel dur len)
  "0x2edb: like SCopy, but moves the events. SIC: the selection receives the event that
PRECEDES the candidate among those that remain in S (on the first round, a fake event).
Returns the number of events cut."
  (let ((dur (c-long dur)) (len (c-long len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (score-rec-date s))
               (limit (u32 (+ dur d0)))
               (head-s (fake-event (score-rec-next s)))
               (prev head-s)
               (e (score-rec-next s))
               (head-d (progn (SClearAll dst) (fake-event nil)))
               (tail head-d)
               (n 0))
          (loop while (and e (< (date-of e) limit) (< n len))
                do (if (or (null sel) (/= 0 (select-byte sel prev)))
                       (let ((next (link-of e)))
                         (setf (link-of prev) next)
                         (incf n)
                         (setf (date-of e) (u32 (- (date-of e) d0))
                               (link-of tail) e
                               tail e
                               e next))
                       (setf prev e
                             e (link-of e))))
          (setf (link-of tail) nil
                (score-rec-next s) (link-of head-s)
                (score-rec-next dst) (link-of head-d))
          n))))

(defun SSplice (s dst dur len)
  "0x2f85: SCut without selection, then moves back by dur the date of the events remaining
after the cursor. If dur > 200,000,000, the shift becomes date(next) - current date; SIC: the
binary crashed if nothing remained after the cursor."
  (let ((dur (c-long dur)) (len (c-long len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (score-rec-date s))
               (n (SCut s dst nil dur len)))
          (when (> dur 200000000)
            (unless (score-rec-next s)
              (error "SSplice : le binaire de 2011 plantait ici (plus rien après le curseur)."))
            (setf dur (midishare::s32 (u32 (- (date-of (score-rec-next s)) d0)))))
          (loop for e = (score-rec-next s) then (link-of e)
                while e
                do (setf (date-of e) (u32 (- (date-of e) dur))))
          n))))

;;; ------------------------------------------------------------------ mix, insert

(defun SMix (s src sel trs dur len)
  "0x351f: mixes into S, from its current date, the copies of the selected events of SRC with
date < dur (at most len), each one after the events of the same date. SRC is brought back to
its beginning. If TRS changes a date, SSort. Returns the number of copies inserted."
  (let ((dur (c-long dur)) (len (c-long len)))
    (if (or (null s) (null src) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (score-rec-date s))
               (head (fake-event (score-rec-next s)))
               (ins head)
               (cur (score-rec-next s))
               (n 0)
               (changed nil))
          (loop while (score-rec-prev src) do (step-backward src))
          (setf (score-rec-date src) 0)
          (loop for e = (score-rec-next src) then (link-of e)
                while (and e (< (date-of e) (u32 dur)) (< n len))
                do (when (selected-p sel e)
                     (let ((c (MidiCopyEv e)))
                       (when c
                         (when trs
                           (let ((old-date (date-of c)))
                             (funcall trs c)
                             (when (/= old-date (date-of c)) (setf changed t))))
                         (setf (date-of c) (u32 (+ (date-of c) d0)))
                         (loop while (and cur (>= (date-of c) (date-of cur)))
                               do (setf ins cur
                                        cur (link-of cur)))
                         (incf n)
                         (setf (link-of ins) c
                               (link-of c) cur
                               ins c)))))
          (setf (score-rec-next s) (link-of head))
          (when changed (SSort s))
          n))))

(defun SInsert (s src sel trs dur len)
  "0x3647: adds dur to the date of the events after the cursor of S, then SMix. SIC: SRC is
not tested before the shift."
  (let ((d (c-long dur)))
    (if (or (null s) (<= d 0))
        0
        (progn
          (loop for e = (score-rec-next s) then (link-of e)
                while e
                do (setf (date-of e) (u32 (+ (date-of e) d))))
          (SMix s src sel trs dur len)))))

;;; ------------------------------------------------------------------ transformations

(defun STransform (s trs sel dur len)
  "0x348a: applies TRS to the selected events of the segment. Argument order of the binary:
(s trs sel dur len); the CFFI interface named the two callbacks the other way round. If a date
changes, SSort. Returns the number of events transformed."
  (let ((dur (c-long dur)) (len (c-long len)) (n 0) (changed nil))
    (if (or (null s) (null trs) (<= dur 0))
        0
        (let ((limit (u32 (+ dur (score-rec-date s)))))
          (loop for e = (score-rec-next s) then next
                for old-date = (and e (date-of e))
                for next = (and e (link-of e))
                while (and e (< old-date limit) (< n len))
                do (when (selected-p sel e)
                     (incf n)
                     (funcall trs e)
                     (when (/= old-date (date-of e)) (setf changed t))))
          (when changed (SSort s))
          n))))

(defun sort-key (date)
  "Key of the radix sort of SSort: the date itself on ppc; on i386, the byte-swapped date,
since the last pass there is on the low-order byte."
  (if *i386-sort*
      (logior (ash (ldb (byte 8 0) date) 24) (ash (ldb (byte 8 8) date) 16)
              (ash (ldb (byte 8 16) date) 8) (ldb (byte 8 24) date))
      date))

(defun SSort (s)
  "0x331c: stable radix sort of the events by date (see sort-key). Starting order: the events
after the cursor, in order, then those before it, reversed. The cursor comes back before the
first event with date >= the old current date, which is kept."
  (let ((evs '()))
    (loop for e = (score-rec-next s) then (link-of e) while e do (push e evs))
    (loop for e = (score-rec-prev s) then (link-of e) while e do (push e evs))
    ;; A least-significant-digit-first radix sort is a stable sort on the whole key.
    (setf evs (stable-sort (nreverse evs) #'< :key (lambda (e) (sort-key (date-of e)))))
    (loop for (e . others) on evs do (setf (link-of e) (car others)))
    (let ((d (midishare::s32 (score-rec-date s))))
      (setf (score-rec-prev s) nil
            (score-rec-next s) (first evs)
            (score-rec-pos s) 0
            (score-rec-date s) 0)
      (when (< d 0) (setf d 0))
      (loop while (and (score-rec-next s) (< (date-of (score-rec-next s)) d))
            do (step-forward s))
      (setf (score-rec-date s) d)))
  (values))

;;; ------------------------------------------------------------------ SMatchKeyOff

(defun matching-note-p (on off pitch)
  "True if the pending note ON matches the note end OFF (MatchOn)."
  (and on (= (pitch on) pitch) (= (port on) (port off)) (= (chan on) (chan off))))

(defun SMatchKeyOff (s)
  "0x30e0: replaces each (KeyOn, KeyOff) pair with a note. Table of 512 slots indexed by
((pitch << 4) | chan) & 511, probed downwards. Duration = (short)(KeyOff date - KeyOn date).
SIC: at the end, cursor at the end, current date 0. Returns the number of notes formed."
  (if (null s)
      0
      (let ((table (make-array 512 :initial-element nil))
            (n 0)
            (free 512))
        (loop while (score-rec-prev s) do (step-backward s))
        (setf (score-rec-date s) 0)
        (loop for e = (score-rec-next s)
              while e
              do (let ((type (midishare::ev-type e)))
                   (cond
                     ((and (= type typeKeyOn) (/= (vel e) 0))
                      (when (> free 0)
                        (let ((k (logand (logior (ash (pitch e) 4) (chan e)) #x1FF)))
                          (loop while (aref table k) do (setf k (logand (1- k) #x1FF)))
                          (decf free)
                          (setf (aref table k) e)))
                      (step-forward s))
                     ((or (= type typeKeyOff) (and (= type typeKeyOn) (= (vel e) 0)))
                      (let* ((p (pitch e))
                             (key (logand (logior (ash p 4) (chan e)) #x1FF))
                             (k (or (loop for k from key downto 0
                                          when (matching-note-p (aref table k) e p) return k)
                                    (loop for k from #x1FF above key
                                          when (matching-note-p (aref table k) e p) return k))))
                        (if (null k)
                            (step-forward s)
                            (let ((on (aref table k)))
                              (incf n)
                              (setf (aref table k) nil)
                              (incf free)
                              (setf (midishare::ev-type on) typeNote)
                              (midishare::set-info-16 on 1 (u32 (- (date-of e) (date-of on))))
                              (setf (score-rec-next s) (link-of e))))))
                     (t (step-forward s)))))
        n)))

;;; ------------------------------------------------------------------ original callbacks
;;;
;;; The C selection and transformation callbacks (cffi:defcallback c-select-int and
;;; c-transform-int) become Lisp functions, with an unchanged body.

;;...................................................................: c-select

(defvar *selection*)

(defun c-select-int (ev)
  (restart-case
      (handler-bind ((error
                      #'(lambda (c)
                          (declare (ignore c))
                          (invoke-restart 'callback-error-exit))))
        (if (or (null *selection*) (funcall *selection* ev)) 1 0))
    (callback-error-exit ()
      (format
       t "~&Caught error under c-select callback~%")
      (values))))

(defvar c-select #'c-select-int)

;;...................................................................: c-transform

(defvar *transformation*)

(defun c-transform-int (ev)
  (restart-case
      (handler-bind ((error
                      #'(lambda (c)
                          (declare (ignore c))
                          (invoke-restart 'callback-error-exit))))

        (funcall *transformation* ev))
    (callback-error-exit ()
      (format
       t "~&Caught error under c-transform callback~%")
      (values))))

(defvar c-transform #'c-transform-int)
