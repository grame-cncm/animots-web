;;;; -*- coding: utf-8 -*-
;;;; Répétition sous SBCL d'une session de Gerland en temps réel, sortie muette.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-session.lisp [--minutes M] [--periode S] [--graine N]
;;;;                [--journal CHEMIN] [--dossier DOSSIER]
;;;;
;;;; Charge Animots, puis lance l'essai de lisp/essai-session.lisp comme lisp/lance-gerland.lisp
;;;; le fait dans LispWorks : restart-function (open-play-session, bouton Start), horloge réelle
;;;; de MidiShare, minuteries de Gerland. Rien ne sort : le pilote compte les messages et suit les
;;;; notes tenues. Au bout de M minutes (10 par défaut), l'essai est arrêté et le bilan écrit.
;;;;
;;;; DOSSIER remplace out/ pour le journal de Gerland (animots-session) et le journal d'essai.
;;;; Le journal (out/essai-….log, ou CHEMIN) reçoit une ligne toutes les S secondes (60 par
;;;; défaut). Code de sortie 1 si le journal contient une ligne « ATTENTION » (erreur attrapée par
;;;; MidiShare émulé, note tenue après l'arrêt, rapport impossible) ou si aucune partie n'a été
;;;; jouée ; 0 sinon. Une erreur non attrapée dans une minuterie arrête SBCL avec le code 1.
;;;;
;;;; Ce que la répétition ne vérifie pas : les fenêtres CAPI (réduites à rien sous SBCL), le tas
;;;; et le ramasse-miettes de LispWorks, la sortie CoreMIDI. C'est l'objet de l'essai dans
;;;; LispWorks (lisp/lance-gerland.lisp).

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(defun option (nom defaut)
  (let ((reste (member nom (cdr sb-ext:*posix-argv*) :test #'string=)))
    (if reste (second reste) defaut)))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "charge-animots.lisp" *ici*))
      (load (merge-pathnames "essai-session.lisp" *ici*) :external-format :utf-8))
  (error (e)
    (format t "ÉCHEC du chargement :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :animots)

(declaim (sb-ext:muffle-conditions style-warning warning))

(defun lignes-attention (chemin)
  "Lignes du journal CHEMIN qui contiennent « ATTENTION »."
  (with-open-file (s chemin :external-format :utf-8)
    (loop for ligne = (read-line s nil) while ligne
          when (search "ATTENTION" ligne) collect ligne)))

(let* ((minutes (let ((*read-default-float-format* 'double-float))
                  (read-from-string (cl-user::option "--minutes" "10"))))
       (periode (parse-integer (cl-user::option "--periode" "60")))
       (graine (cl-user::option "--graine" nil))
       (journal (cl-user::option "--journal" nil))
       (dossier (cl-user::option "--dossier" nil)))
  (when dossier
    (setf *session-directory* (pathname (if (char= (char dossier (1- (length dossier))) #\/)
                                            dossier
                                            (concatenate 'string dossier "/")))))
  (when graine
    (setf *random-state* (sb-ext:seed-random-state (parse-integer graine))))
  ;; Les sorties de Gerland sur *standard-output* (print 'start…) restent au terminal ; MidiShare
  ;; émulé écrit ses lignes « ATTENTION » au journal et sur l'erreur standard.
  (setf midishare::*log* *error-output*)
  (let ((chemin (demarrer-essai :sortie :muette :periode periode :chemin journal)))
    (sleep (* minutes 60))
    (let* ((bilan (arreter-essai))
           (attention (lignes-attention chemin))
           (echec (or attention (< (getf bilan :parties) 1))))
      (when (< (getf bilan :parties) 1)
        (format t "ÉCHEC : aucune partie jouée.~%"))
      (format t "~A : ~D ligne(s) « ATTENTION » ; journal : ~A~%"
              (if echec "ÉCHEC" "ok") (length attention) (namestring chemin))
      (finish-output)
      (midishare::stop-clock)
      (sb-ext:exit :code (if echec 1 0) :abort t))))
