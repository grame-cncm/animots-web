;;;; -*- coding: utf-8 -*-
;;;; Émulation de la bibliothèque Player de MidiShare : remplace
;;;; 3-XTD-CLCE/1-MidiFilePlayer/0-Player.lisp.
;;;;
;;;; Mêmes noms, mêmes constantes et même liste d'exports que l'original, dans le paquet
;;;; MIDISHARE. Les structures C (Pos, PlayerState, MidiFileInfos) deviennent des structures
;;;; Lisp, avec les mêmes accesseurs.
;;;;
;;;; État à l'étape 1 : ce que le chargement exécute fonctionne (structures créées par
;;;; 2-Player-Window.lisp). Le lecteur lui-même (OpenPlayer, SetAllTrackPlayer, StartPlayer…)
;;;; sera écrit à l'étape 4.

(in-package :midishare)

(defvar *player-framework* nil)

(defun player-framework ()
  "Tenait lieu de chargement de la bibliothèque Player : il n'y a plus rien à charger."
  (setq *player-framework* t))

(defun close-player-framework ()
    (setq *player-framework* nil))

;;; ------------------------------------------------------------------ constantes (d'origine)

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

;;; ------------------------------------------------------------------ position (Pos)

(defstruct (pos (:constructor MidiNewPos ()))
  "Position en mesure, temps et unité."
  (bar 0) (beat 0) (unit 0))

(defun MidiFreePos (pos) (declare (ignore pos)) (values))

(defun p-bar (e &optional (d nil d?))
  (if d? (setf (pos-bar e) d) (pos-bar e)))
(defun p-beat (e &optional (d nil d?))
  (if d? (setf (pos-beat e) d) (pos-beat e)))
(defun p-unit (e &optional (d nil d?))
  (if d? (setf (pos-unit e) d) (pos-unit e)))

;;; ------------------------------------------------------------------ état (PlayerState)

(defstruct (player-state (:constructor MidiNewPlayerState ()))
  "État du lecteur : date (ms), tempo, signature, position, état, synchronisation."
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
  "Structure MidiFileInfos de la bibliothèque Player."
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

;;; ------------------------------------------------------------------ bouchons (étape 4)

(a-emuler "étape 4 du plan"
  Version OpenPlayer ClosePlayer StartPlayer ContPlayer StopPlayer PausePlayer
  SetRecordModePlayer RecordPlayer SetRecordFilterPlayer SetPosBBUPlayer SetPosMsPlayer
  SetLoopPlayer SetLoopStartBBUPlayer SetLoopEndBBUPlayer SetLoopStartMsPlayer
  SetLoopEndMsPlayer SetSynchroInPlayer SetSynchroOutPlayer SetSMPTEOffsetPlayer
  SetTempoPlayer GetStatePlayer GetEndScorePlayer ForwardStepPlayer BackwardStepPlayer
  GetAllTrackPlayer GetTrackPlayer SetTrackPlayer SetAllTrackPlayer SetParamPlayer
  GetParamPlayer InsertAllTrackPlayer InsertTrackPlayer)

(a-emuler "fichiers MIDI, hors du plan"
  MidiFileSave MidiFileLoad)

(defun open-player (name)
  (OpenPlayer name))

(defun midi-file-load (name seq info)
  (MidiFileLoad name seq info))

(defun midi-file-save (name seq info)
  (MidiFileSave name seq info))

;;; ------------------------------------------------------------------ exports (d'origine)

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
