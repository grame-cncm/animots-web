;;;; -*- coding: utf-8 -*-
;;;; Restorations: functions that Gerland2013-4.lsp calls but whose 2013 source is lost.
;;;;
;;;; play-sequence and start-sequence (Gerland2013-4.lsp) call msh-seq-all-duration, and
;;;; print-sequence calls msh-seq-duration. Neither is defined in any file of CLCE or Prorythme
;;;; that has come down to us: they must have lived in a file of 2013 that is missing. They
;;;; are restored here from the way Gerland uses them, as the user decided on 2 December 2026
;;;; ("Fin du Player"):
;;;;  - msh-seq-all-duration: the length of the part just given to the player, in ms. Gerland
;;;;    shows it, then schedules the next part after that many milliseconds. It is the date of
;;;;    the end of the Player score (GetEndScorePlayer): the last event, note-offs included,
;;;;    plus the 10 ticks of kEndScoreOffset, plus a margin of *end-margin* ms (50), as the
;;;;    user decided on 3 December 2026.
;;;;
;;;;    The margin. The player sends its typeScoreEnd event at the end date, and MidiShare hands
;;;;    it back at the next tick (an event dated at a date already reached goes out at the next
;;;;    tick, msSorter.c), so the player only stops 1 ms after the end date, and later still when
;;;;    the clock thread is late. Without a margin, the timer of next-sequence may expire first:
;;;;    SetAllTrackPlayer refuses the new score (the player is not idle), StartPlayer starts the
;;;;    old one again, and the late typeScoreEnd stops it at once (TEventReceiver::ReceiveStop
;;;;    stops unconditionally). The part is then a silence as long as the previous one: three
;;;;    in 68 parts in LispWorks on 2 December 2026. The margin must exceed the lateness of the
;;;;    clock thread: up to 6 ms measured in LispWorks, 9 ms in SBCL under load, 17 ms with a
;;;;    thread saturating the garbage collector.
;;;;  - msh-seq-duration: the current date of the player, in ms (GetStatePlayer), shown every
;;;;    second by print-sequence.
;;;; Without a player (*session-mf-player* still NIL), both return 0.

(in-package :animots)

(defvar *restored-state* (MidiNewPlayerState)
  "Player state read by the restored functions, apart from the *player-state* of the window.")

(defvar *end-margin* 50
  "Milliseconds added by msh-seq-all-duration to the end of the score, so that the player has
stopped when the next part arrives (see the head of this file). 0 gives back the race.")

(defun msh-seq-all-duration ()
  "Date of the end of the score of the session player, in ms (GetEndScorePlayer), plus
*end-margin*."
  (if *session-mf-player*
      (progn (GetEndScorePlayer *session-mf-player* *restored-state*)
             (+ (s-date *restored-state*) *end-margin*))
      0))

(defun msh-seq-duration ()
  "Current date of the session player, in ms (GetStatePlayer)."
  (if *session-mf-player*
      (progn (GetStatePlayer *session-mf-player* *restored-state*)
             (s-date *restored-state*))
      0))
