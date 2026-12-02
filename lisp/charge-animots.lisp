;;;; -*- coding: utf-8 -*-
;;;; Charge Animots : le code Lisp de 2013 (CLCE, Prorythme, Gerland2013-4.lsp) sur l'émulation
;;;; de MidiShare, de CLCE.framework et de la bibliothèque Player.
;;;;
;;;; LispWorks : charger ce fichier depuis l'IDE (menu File > Load…, ou (load "…/lisp/charge-animots.lisp")
;;;; dans le Listener). L'édition Personal n'a pas de fichier d'initialisation : on recommence à
;;;; chaque session.
;;;; SBCL : charger d'abord lisp/cales/sbcl.lisp (voir lisp/sbcl-charge.lisp, qui fait les deux
;;;; et vérifie le résultat).
;;;;
;;;; Ordre de chargement : celui des dossiers de CLCE en 2013 (2-Libraries, 3-Music/1-MidiShare,
;;;; 3-Music/2-CLCE, 3-XTD-CLCE, 4-Prorythme), chaque fichier natif étant remplacé à sa place
;;;; par son émulation (lisp/emul/). 5-Sessions.lisp (3-XTD-CLCE) vient après le générateur de
;;;; temps, comme en 2013. Les fichiers de Prorythme suivent l'ordre du banc de la phase 4
;;;; (validation/lisp/harness.lisp), déjà éprouvé.
;;;;
;;;; Les fichiers de 2013 sont lus en ISO-8859-1, avec leurs fins de ligne d'origine (CR pour
;;;; 1-Clos-extension.lisp, LF pour les autres), sans être modifiés. Ils sont chargés dans le
;;;; paquet ANIMOTS (lisp/emul/paquets.lisp), qui tient lieu de CL-USER.

(defpackage :animots-chargeur
  (:use :common-lisp)
  (:export #:charger #:*fichiers-charges* #:*avertissements* #:*fichier-courant*))

(in-package :animots-chargeur)

(defvar *racine*
  (make-pathname :name nil :type nil :version nil :defaults (or *load-truename* *default-pathname-defaults*))
  "Dossier lisp/ du projet.")

(defvar *racine-projet*
  (make-pathname :directory (butlast (pathname-directory *racine*)) :defaults *racine*)
  "Dossier du projet animots-web.")

(defparameter *ordre*
  '((:emul "emul/paquets.lisp")
    (:ancien "clce/1-Clos-extension.lisp")
    (:ancien "clce/2-Case-of.lisp")
    (:ancien "clce/3-Tuples.lisp")
    (:emul "emul/midishare.lisp")              ; à la place de 0-MidiShare-CFFI.lisp
    (:emul "emul/coremidi.lisp")               ; pilote de sortie (à la place du pilote MidiShare)
    (:ancien "clce/2-MidiShare-Extension.lisp")
    (:ancien "clce/3-MidiShare-Predicat.lisp")
    (:emul "emul/midifile.lisp")               ; à la place de 0-MidiFile-Interface.lisp
    (:ancien "clce/1-Midi-Actor.lisp")
    (:emul "emul/midi-appl-interface.lisp")    ; à la place de 2-Midi-Appl-Interface.lisp
    (:ancien "clce/3-Midi-Appl.lisp")
    (:emul "emul/score.lisp")                  ; à la place de 4-Midi-Score-Interface.lisp
    (:ancien "clce/5-Midi-Score.lisp")
    (:emul "emul/player.lisp")                 ; à la place de 0-Player.lisp
    (:ancien "clce/2-Player-Window.lisp")
    (:source "clce/1-TimeGenerators.lisp")
    (:ancien "clce/5-Sessions.lisp")          ; déclare *session-mf-player*
    (:source "clce/1MidiShare-Tempi.lisp")
    (:source "clce/2GenerateursPAJ.lisp")
    (:source "clce/6Enigma.lisp")
    (:source "clce/7Rythmes.lisp")
    (:source "clce/3Note-Midi-Finale.lisp")
    (:source "clce/4Processus.lisp")
    (:ancien "clce/8Player.lisp")
    (:emul "emul/restorations.lisp")           ; msh-seq-all-duration, msh-seq-duration (perdues)
    (:source "Gerland2013-4.lsp"))
  "Fichiers à charger, dans l'ordre : (genre chemin). :emul est un fichier de l'émulation (UTF-8),
relatif à lisp/ ; :ancien un fichier CLCE de 2013 copié dans lisp/clce/ ; :source un fichier de
2013 déjà présent dans source/ (Prorythme et Gerland, communs avec le portage JavaScript).")

(defvar *fichiers-charges* '() "Fichiers chargés, dans l'ordre.")
(defvar *avertissements* '() "Avertissements du chargement : (fichier . message).")
(defvar *fichier-courant* nil "Fichier en cours de chargement, pour situer une erreur.")

(defun chemin (genre relatif)
  "Chemin complet d'un fichier de *ORDRE*."
  (merge-pathnames relatif (if (eq genre :source)
                               (merge-pathnames "source/" *racine-projet*)
                               *racine*)))

(defun fins-de-ligne (chemin)
  "Fins de ligne du fichier : :CR s'il n'a que des retours chariot, :LF sinon."
  (with-open-file (s chemin :element-type '(unsigned-byte 8))
    (let ((cr 0) (lf 0))
      (loop for octet = (read-byte s nil) while octet
            do (case octet (13 (incf cr)) (10 (incf lf))))
      (if (and (> cr 0) (= lf 0)) :cr :lf))))

(defun charger-ancien (chemin)
  "Charge un fichier de 2013 sans le modifier : ISO-8859-1, fins de ligne d'origine, paquet ANIMOTS."
  (let ((*package* (find-package :animots)))
    #+lispworks
    (load chemin :external-format (list :latin-1 :eol-style (fins-de-ligne chemin)))
    #-lispworks
    ;; SBCL ne connaît pas les fins de ligne CR : le texte est lu tel quel, et seules les fins
    ;; de ligne sont converties, sans quoi un commentaire ; s'étendrait à tout le fichier.
    (let* ((texte (with-open-file (s chemin :external-format :latin-1)
                    (let ((chaine (make-string (file-length s))))
                      (subseq chaine 0 (read-sequence chaine s)))))
           (texte (if (eq (fins-de-ligne chemin) :cr) (substitute #\Newline #\Return texte) texte)))
      (load (make-string-input-stream texte)))))

(defun charger-emul (chemin)
  "Charge un fichier de l'émulation (UTF-8, chaque fichier fixe son paquet)."
  (let ((*package* (find-package :cl-user)))
    (load chemin :external-format :utf-8)))

(defun charger (&key (taire-avertissements t))
  "Charge tous les fichiers de *ORDRE*. Les avertissements sont recueillis dans *AVERTISSEMENTS*
(et tus si TAIRE-AVERTISSEMENTS). Rend la liste des fichiers chargés."
  (setf *fichiers-charges* '() *avertissements* '())
  (handler-bind ((warning (lambda (c)
                            (push (cons *fichier-courant* (princ-to-string c)) *avertissements*)
                            (when taire-avertissements (muffle-warning c)))))
    (loop for (genre relatif) in *ordre*
          for p = (chemin genre relatif)
          do (setf *fichier-courant* relatif)
             (if (eq genre :emul) (charger-emul p) (charger-ancien p))
             (push relatif *fichiers-charges*)))
  (setf *fichier-courant* nil)
  (setf *fichiers-charges* (nreverse *fichiers-charges*)))

(charger)

(format t "~&;; Animots chargé : ~D fichiers, ~D avertissements.~%"
        (length *fichiers-charges*) (length *avertissements*))
