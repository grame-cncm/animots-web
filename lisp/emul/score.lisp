;;;; -*- coding: utf-8 -*-
;;;; Émulation de CLCE.framework (fonctions S…) : remplace 2-CLCE/4-Midi-Score-Interface.lisp.
;;;;
;;;; Dans le framework C, une partition est une liste d'événements MidiShare avec un curseur.
;;;; Les fonctions S… seront reconstituées à l'étape 3 du plan, d'après le désassemblage du
;;;; binaire i386 (référence C en cours dans lisp/reference/clce-framework/).
;;;;
;;;; État à l'étape 1 : SNew rend une partition vide, que 5-Midi-Score.lisp crée dès le
;;;; chargement (*midi-scrap*, *midi-trash*, *out*). Les autres fonctions sont des bouchons.
;;;;
;;;; Les rappels C de sélection et de transformation (cffi:defcallback c-select-int et
;;;; c-transform-int) deviennent des fonctions Lisp, au corps inchangé.

(in-package :animots)

(defstruct (partition (:constructor SNew ()))
  "Partition du framework CLCE (provisoire : sa structure sera fixée à l'étape 3)."
  (premier nil)
  (dernier nil))

(midishare::a-emuler "étape 3 du plan"
  SClearAll SFree SCurDate SPrevPos SNextPos SPrevEv SNextEv SSize SDuration
  SGoBeginDate SGoEndDate SGoBeforePos SGoAfterPos SMoveAtDate
  SForwardRead SBackwardRead SForwardWrite SBackwardWrite SRemoveEv
  SCopy SCut SSplice SMix SInsert STransform SSort SMatchKeyOff)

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
