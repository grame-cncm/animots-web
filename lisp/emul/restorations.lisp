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
;;;;    plus the 10 ticks of kEndScoreOffset. A shorter value would let the next part arrive
;;;;    while the player still plays: SetAllTrackPlayer would then be refused and StartPlayer
;;;;    would replay the old part.
;;;;  - msh-seq-duration: the current date of the player, in ms (GetStatePlayer), shown every
;;;;    second by print-sequence.
;;;; Without a player (*session-mf-player* still NIL), both return 0.

(in-package :animots)

(defvar *restored-state* (MidiNewPlayerState)
  "Player state read by the restored functions, apart from the *player-state* of the window.")

(defun msh-seq-all-duration ()
  "Date of the end of the score of the session player, in ms (GetEndScorePlayer)."
  (if *session-mf-player*
      (progn (GetEndScorePlayer *session-mf-player* *restored-state*)
             (s-date *restored-state*))
      0))

(defun msh-seq-duration ()
  "Current date of the session player, in ms (GetStatePlayer)."
  (if *session-mf-player*
      (progn (GetStatePlayer *session-mf-player* *restored-state*)
             (s-date *restored-state*))
      0))
