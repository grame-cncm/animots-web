;;;; -*- coding: utf-8 -*-
;;;; Replaces 2-CLCE/2-Midi-Appl-Interface.lisp (2001, GRAME; LispWorks version of 2010).
;;;;
;;;; The original text is taken over as is, with three differences:
;;;;  - the C callbacks (cffi:defcallback call-alarm-int and call-task-int) become Lisp
;;;;    functions, which the emulation's scheduler will call directly. call-alarm and call-task
;;;;    designate these functions instead of C pointers;
;;;;  - disable-interrupts takes the emulation lock (midishare::with-lock-held): in 2013, it
;;;;    masked the interrupts through which MidiShare called Lisp; here, it is a separate
;;;;    thread that has to be excluded.
;;;; As in the original, call-alarm-int uses the macro if-self before its definition
;;;; (3-Midi-Appl.lisp) and set-appl-alarm refuses to work: context alarms were not usable in
;;;; 2013 and are not usable here either.

(in-package :animots)

;; Conservee pour avantage multi-plateforme meme si equivalente a mp:with-interrupts-blocked
;; de LispWorks v.6 (DLO)
(defmacro disable-interrupts (&body body)
  `(midishare::with-lock-held ,@body))

;;...................................................................: set-appl-alarm
(defun set-appl-alarm (ref callback)
  (declare (ignore ref callback))
  (error "set-appl-alarm not supported")
  )

;;...................................................................: remove-appl-alarm
(defun remove-appl-alarm (ref)
  (declare (ignore ref))
  (error "remove-appl-alarm not supported")
  )

(defun call-alarm-int (refnum code)
  (mp:allowing-block-interrupts t
     (if-self refnum
            (if (my applalarm)
              (funcall (my applalarm) self code))
            ())
))

(defvar call-alarm #'call-alarm-int)


;;                                   Gestion des taches
;;========================================================================================

;;...................................................................: call-task

(defun call-task-int (date refnum tasknum arg2 arg3)
  (declare (ignore date arg2 arg3))
  (mp:allowing-block-interrupts t
   (let ((self (midi-get-lisp-appl refnum))
         task)
     (when self
       (with-slots (tasktbl freetbl) self
         (setq task (aref tasktbl tasknum))
         (unless (numberp task)
           (setf (aref tasktbl tasknum) freetbl)
           (setf freetbl tasknum)
           (apply (car task) (cdr task))))))
))


(defvar call-task #'call-task-int)

;;                         Animation des midi-appl en tache de fond
;;========================================================================================

;; essai pour Robert Pascal (YO 19/05/98)
;;---------------------------------------
;; le principe est le suivant : plutot que de mettre les traitements dans un process,
;; ils sont mis dans la fonction appelee par le system pour savoir s'il faut reveiller le
;; process. Le process lui meme est donc toujours bloque !!!

(defvar *midishare-process*)

(defun midishare-process ()
  (loop (mp:process-wait "midishare background process" #'process-events-or-tasks-p)))

(defun install-background ()
  (setq *idle-sleep-ticks* 0)
  (setq *foreground-sleep-ticks* 0)
  (setq *background-sleep-ticks* 0)
  (setf *midishare-process* (mp:process-run-function "midishare-process" '(:priority 2) #'midishare-process ))
  )

;;...................................................................: remove-background
(defun remove-background ()
  (if *midishare-process*
    (mp:process-kill *midishare-process*))
  (setf *midishare-process* nil))
