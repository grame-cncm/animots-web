;;;; -*- coding: utf-8 -*-
;;;; Remplace 2-CLCE/0-MidiFile-Interface.lisp (fichiers MIDI de CLCE.framework).
;;;;
;;;; Gerland n'écrit ni ne lit de fichier MIDI : ces fonctions restent des bouchons, hors du
;;;; plan. Ne sont réels que ce que le chargement de CLCE exécute (clce-framework, appelé par
;;;; install-clce dans 3-Midi-Appl.lisp), les paramètres et la petite structure MidiFileInfos.
;;;;
;;;; Comme l'original, ce fichier redéfinit midi-get-version, déjà défini par
;;;; 2-MidiShare-Extension.lisp : en 2013, elle rendait donc la version des fichiers MIDI.

(in-package :animots)

(use-package :midishare)

(defvar *clce-framework* nil)

(defun clce-framework ()
  "Tenait lieu de chargement de CLCE.framework : il n'y a plus rien à charger."
  (setq *clce-framework* t))

(defparameter clce-midifile0  0)
(defparameter clce-midifile1  1)
(defparameter clce-midifile2  2)

(defparameter clce-TicksPerQuarterNote	0)
(defparameter clce-Smpte24		24)
(defparameter clce-Smpte25		25)
(defparameter clce-Smpte29		29)
(defparameter clce-Smpte30		30)

(defparameter clce-noErr	        0)
(defparameter clce-ErrOpen	        1)
(defparameter clce-ErrRead		2)
(defparameter clce-ErrWrite		3)
(defparameter clce-ErrVol	        4)
(defparameter clce-ErrGetInfo 		5)
(defparameter clce-ErrSetInfo		6)
(defparameter clce-ErrMidiFileFormat	7)

(defparameter clce-MidiFileReadMode 	0)
(defparameter clce-MidiFileAppendMode 	1)

(defparameter clce-MidiFileFormat0 	0)
(defparameter clce-MidiFileFormat1 	1)
(defparameter clce-MidiFileFormat2 	2)

(defstruct (midifile-infos (:constructor make-midifile-infos ()))
  "Structure MidiFileInfos du framework : format, définition du temps, résolution, pistes."
  (format 0) (timedef 0) (clicks 0) (tracks 0))

(defun free-midifile-infos (info) (declare (ignore info)) (values))

(defun clce-mf-format (e &optional (d nil d?))
  (if d? (setf (midifile-infos-format e) d) (midifile-infos-format e)))
(defun clce-mf-timedef (e &optional (d nil d?))
  (if d? (setf (midifile-infos-timedef e) d) (midifile-infos-timedef e)))
(defun clce-mf-clicks (e &optional (d nil d?))
  (if d? (setf (midifile-infos-clicks e) d) (midifile-infos-clicks e)))
(defun clce-mf-tracks (e)
  (midifile-infos-tracks e))

(defun path2unixpath (path)
  path)

(midishare::a-emuler "fichiers MIDI, hors du plan"
  midi-get-version MidiFilesVersion
  clce-MidiFileSave clce-MidiFileLoad MidiFileCountTracks clce-MidiShareSave clce-MidiShareLoad
  MidiFileOpen MidiFileOpen1 MidiFileCreate MidiFileCreate1 MidiFileClose
  MidiFileOpenTrack MidiFileNewTrack MidiFileCloseTrack MidiFileChooseTrack
  MidiFileReadEv MidiFileReadTrack MidiFileWriteEv MidiFileWriteTrack
  midifile-c-load midifile-c-save midifile-count-tracks midishare-c-save midishare-c-load)
