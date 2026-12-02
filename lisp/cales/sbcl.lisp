;;;; -*- coding: utf-8 -*-
;;;; Cales SBCL : ce que LispWorks fournit et que le code de 2013 emploie.
;;;;
;;;; À charger avant lisp/charge-animots.lisp, sous SBCL seulement. LispWorks a ces paquets en
;;;; propre ; SBCL n'en reçoit ici que la partie utilisée par CLCE et Gerland :
;;;;  - MP (processus et minuteries) : réalisé avec sb-thread et les minuteries de sb-ext, qui
;;;;    tournent dans leur propre fil (:thread t) ;
;;;;  - CAPI (fenêtres) : réduit à des fonctions sans effet. Les fenêtres de Gerland et du
;;;;    lecteur n'existent que sous LispWorks.

(defpackage :mp
  (:use :cl)
  (:export #:make-timer #:schedule-timer-relative #:schedule-timer-relative-milliseconds
           #:unschedule-timer #:allowing-block-interrupts #:process-run-function
           #:process-wait #:process-kill))

(defpackage :capi
  (:use :cl)
  (:export #:define-interface #:push-button #:text-input-pane #:row-layout #:column-layout
           #:apply-in-pane-process #:execute-with-interface-if-alive #:text-input-pane-text
           #:display))

(in-package :mp)

(defun make-timer (function &rest arguments)
  "Minuterie qui appellera (apply FUNCTION ARGUMENTS) dans son propre fil."
  (sb-ext:make-timer (lambda () (apply function arguments)) :thread t :name "minuterie"))

(defun schedule-timer-relative (timer secondes &optional repetition)
  "Déclenche TIMER dans SECONDES, puis toutes les REPETITION secondes si elle est donnée."
  (sb-ext:schedule-timer timer secondes :repeat-interval repetition))

(defun schedule-timer-relative-milliseconds (timer ms &optional repetition-ms)
  "Comme schedule-timer-relative, en millisecondes."
  (sb-ext:schedule-timer timer (/ ms 1000) :repeat-interval (and repetition-ms (/ repetition-ms 1000))))

(defun unschedule-timer (timer)
  "Annule TIMER s'il est programmé."
  (sb-ext:unschedule-timer timer))

(defmacro allowing-block-interrupts (drapeau &body corps)
  "Sous LispWorks 6, masquait les interruptions. Sous SBCL, sans objet : CORPS seul."
  (declare (ignore drapeau))
  `(progn ,@corps))

(defun process-run-function (nom options function &rest arguments)
  "Lance (apply FUNCTION ARGUMENTS) dans un nouveau fil ; OPTIONS (priorité…) est ignoré."
  (declare (ignore options))
  (sb-thread:make-thread (lambda () (apply function arguments)) :name nom))

(defun process-wait (raison predicat)
  "Attend que PREDICAT soit vrai, en le testant toutes les 10 ms."
  (declare (ignore raison))
  (loop until (funcall predicat) do (sleep 0.01)))

(defun process-kill (fil)
  "Arrête le fil."
  (sb-thread:terminate-thread fil))

(in-package :capi)

(defmacro define-interface (name superclasses slots &rest options)
  "Les fenêtres CAPI n'existent pas sous SBCL : l'interface devient une classe sans
emplacement, pour que make-instance réussisse (open-msh-player et open-play-session créent leur
fenêtre). Chaque accesseur de panneau (:accessor dans :panes) rend NIL : écrire dans un panneau
(text-input-pane-text) est alors sans effet, comme l'affichage."
  (declare (ignore superclasses slots))
  (let ((accesseurs (loop for (cle . corps) in options
                          when (eq cle :panes)
                            append (loop for panneau in corps
                                         for a = (getf (cddr panneau) :accessor)
                                         when a collect a))))
    `(progn
       (defclass ,name () ())
       ,@(loop for a in accesseurs
               collect `(defmethod ,a ((interface ,name)) nil))
       ',name)))

(defun apply-in-pane-process (&rest r) (declare (ignore r)) nil)

(defun execute-with-interface-if-alive (interface function &rest arguments)
  "Sans fenêtres, il n'y a pas de processus d'interface : FUNCTION est appliquée tout de suite,
dans le processus courant. Rend vrai, comme pour une interface vivante."
  (declare (ignore interface))
  (apply function arguments)
  t)
(defun display (&rest r) (declare (ignore r)) nil)
(defun text-input-pane-text (&rest r) (declare (ignore r)) nil)
(defun (setf text-input-pane-text) (valeur &rest r) (declare (ignore r)) valeur)
