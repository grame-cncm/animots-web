;;;; -*- coding: utf-8 -*-
;;;; Charge Animots sous SBCL et vérifie que le chargement a bien construit l'essentiel.
;;;;
;;;; Les deux dernières vérifications font jouer l'émulation de MidiShare à travers l'API de
;;;; CLCE, en horloge simulée : une note envoyée par « clce », une fonction différée.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-charge.lisp
;;;; Code de sortie 0 si tout est chargé et vérifié, 1 sinon (le fichier fautif est nommé).
;;;; tests/lisp-chargement.test.js lance ce script (sauté sans SBCL).

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(defun verifications ()
  "Liste de (description . vrai-ou-faux) sur l'état laissé par le chargement."
  (let* ((animots (find-package :animots))
         (sym (lambda (nom) (find-symbol nom animots)))
         (clce (and (boundp (funcall sym "CLCE")) (symbol-value (funcall sym "CLCE"))))
         (refnum (and clce (slot-value clce (funcall sym "REFNUM")))))
    (list
     (cons "l'application MidiShare « clce » est ouverte (refnum >= 1)"
           (and (integerp refnum) (>= refnum 1)))
     (cons "« clce » est connectée à MidiShare dans les deux sens"
           (let ((connecte (find-symbol "MIDIISCONNECTED" :midishare)))
             (and (integerp refnum)
                  (= 1 (funcall connecte refnum 0))
                  (= 1 (funcall connecte 0 refnum)))))
     (cons "*out* est une midi-score"
           (let ((out (funcall sym "*OUT*")))
             (and out (boundp out) (typep (symbol-value out) (funcall sym "MIDI-SCORE")))))
     (cons "Prorythme est chargé (prorythme, evenement)"
           (every (lambda (n) (fboundp (funcall sym n))) '("PRORYTHME" "EVENEMENT")))
     (cons "Gerland est chargé (start-sequence, g-parties, sequence-36)"
           (every (lambda (n) (fboundp (funcall sym n))) '("START-SEQUENCE" "G-PARTIES" "SEQUENCE-36")))
     (cons "le pilote CoreMIDI est chargé (coremidi-open, coremidi-output)"
           (every (lambda (n) (fboundp (find-symbol n :midishare))) '("COREMIDI-OPEN" "COREMIDI-OUTPUT")))
     (cons "le lecteur de 2013 est chargé (player1, open-msh-player)"
           (every (lambda (n) (fboundp (funcall sym n))) '("PLAYER1" "OPEN-MSH-PLAYER")))
     (cons "une note envoyée par « clce » sort en key-on, puis en key-on de vélocité nulle"
           (equal (jouer-note clce sym) '((10 0 #x92 60 90) (110 0 #x92 60 0))))
     (cons "midi-funcall : la fonction différée s'exécute à sa date, par la tâche de fond"
           (fonction-differee clce sym)))))

(defun ms (nom)
  "Symbole NOM du paquet MIDISHARE."
  (find-symbol nom :midishare))

(defun jouer-note (clce sym)
  "Envoie par clce, en horloge simulée, une note à la date 10 ; rend la sortie MIDI."
  (let ((sortie '()))
    (funcall (ms "SIMULATED-CLOCK") 0)
    (setf (symbol-value (ms "*OUTPUT*"))
          (lambda (date port octets) (push (list* date port (coerce octets 'list)) sortie)))
    (funcall (funcall sym "MIDI-SEND") clce
             (funcall (funcall sym "NOTE") :date 10 :pitch 60 :vel 90 :dur 100 :chan 2))
    (funcall (ms "ADVANCE-TO") 1000)
    (setf (symbol-value (ms "*OUTPUT*")) nil)
    (reverse sortie)))

(defun fonction-differee (clce sym)
  "midi-funcall à la date 1500 ; vrai si la fonction ne s'exécute qu'une fois la date passée et
la tâche de fond (process-events-or-tasks-p) appelée."
  (let ((appelee nil))
    (funcall (funcall sym "MIDI-FUNCALL") clce 1500 (lambda () (setf appelee t)))
    (funcall (ms "ADVANCE-TO") 1499)
    (funcall (funcall sym "PROCESS-EVENTS-OR-TASKS-P"))
    (let ((avant appelee))
      (funcall (ms "ADVANCE-TO") 1500)
      (funcall (funcall sym "PROCESS-EVENTS-OR-TASKS-P"))
      (and (not avant) appelee))))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "charge-animots.lisp" *ici*)))
  (error (e)
    (format t "ÉCHEC du chargement de ~A :~%  ~A~%"
            (and (find-package :animots-chargeur)
                 (symbol-value (find-symbol "*FICHIER-COURANT*" :animots-chargeur)))
            e)
    (sb-ext:exit :code 1 :abort t)))

(let ((fichiers (symbol-value (find-symbol "*FICHIERS-CHARGES*" :animots-chargeur)))
      (avertissements (symbol-value (find-symbol "*AVERTISSEMENTS*" :animots-chargeur)))
      (echecs 0))
  (format t "Chargement : ~D fichiers, ~D avertissements.~%" (length fichiers) (length avertissements))
  (dolist (v (verifications))
    (format t "  ~:[ÉCHEC~;ok   ~] ~A~%" (cdr v) (car v))
    (unless (cdr v) (incf echecs)))
  (sb-ext:exit :code (if (zerop echecs) 0 1)))
