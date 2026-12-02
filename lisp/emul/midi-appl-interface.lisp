;;;; -*- coding: utf-8 -*-
;;;; Remplace 2-CLCE/2-Midi-Appl-Interface.lisp (2001, GRAME ; version LispWorks de 2010).
;;;;
;;;; Le texte d'origine est repris tel quel, à trois différences près :
;;;;  - les rappels C (cffi:defcallback call-alarm-int et call-task-int) deviennent des fonctions
;;;;    Lisp, que l'ordonnanceur de l'émulation appellera directement. call-alarm et call-task
;;;;    désignent ces fonctions au lieu de pointeurs C ;
;;;;  - disable-interrupts prend le verrou de l'émulation (midishare::avec-verrou) : en 2013, il
;;;;    masquait les interruptions par lesquelles MidiShare appelait Lisp ; ici, c'est un
;;;;    processus à part qu'il faut exclure.
;;;; Comme à l'origine, call-alarm-int emploie la macro if-self avant sa définition
;;;; (3-Midi-Appl.lisp) et set-appl-alarm refuse de servir : les alarmes de contexte n'étaient
;;;; pas utilisables en 2013 et ne le sont pas davantage ici.

(in-package :animots)

;; Conservee pour avantage multi-plateforme meme si equivalente a mp:with-interrupts-blocked
;; de LispWorks v.6 (DLO)
(defmacro disable-interrupts (&body body)
  `(midishare::avec-verrou ,@body))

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
