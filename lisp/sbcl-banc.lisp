;;;; -*- coding: utf-8 -*-
;;;; Fait tourner les cas du banc de la phase 4 sur le code d'origine chargé avec l'émulation.
;;;;
;;;; Le banc de la phase 4 (validation/lisp/harness.lisp) remplace la partition *out* par une
;;;; simple liste : il ne dit rien de CLCE.framework. Ici, au contraire, *out* est la vraie
;;;; midi-score de 5-Midi-Score.lisp, sur les fonctions S… de lisp/emul/score.lisp et les
;;;; événements de lisp/emul/midishare.lisp. Les deux sorties ont le même format JSON :
;;;; validation/compare-emulation.js les compare.
;;;;
;;;; Mêmes conditions que le banc : le générateur d'aléa mulberry32 de core/random.js, posé
;;;; par animots::*random*, la même graine, l'oubli des flux partagés avant chaque cas, et
;;;; print-dialog réduit à retenir le nom de la séquence (il écrit sinon dans la fenêtre CAPI).
;;;;
;;;; Usage :
;;;;   sbcl --script lisp/sbcl-banc.lisp <sortie.json> <cas>...
;;;; Cas : ceux de harness.lisp (seq:<n>:<graine>:<fin>, essai:<nom>:<graine>,
;;;; parties:<graine>:<nombre>).
;;;; Sortie : {"cases":[{"case":…,"parts":[{"label":…,"error":…,"events":[[type,date,…]…]}]}]}

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "charge-animots.lisp" *ici*)))
  (error (e)
    (format *error-output* "ÉCHEC du chargement : ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :animots)

(declaim (sb-ext:muffle-conditions style-warning warning))

;;; ------------------------------------------------------------------ aléa (core/random.js)

(defvar *etat* 0 "État de mulberry32, entier de 32 bits.")

(defun tirage-suivant ()
  "Tirage suivant de mulberry32, flottant double dans [0, 1), calculé bit à bit comme dans
core/random.js et dans le banc de la phase 4."
  (flet ((u (x) (ldb (byte 32 0) x)))
    (setf *etat* (u (+ *etat* #x6d2b79f5)))
    (let ((tt *etat*))
      (setf tt (u (* (logxor tt (ash tt -15)) (logior tt 1))))
      (setf tt (logxor tt (u (+ tt (u (* (logxor tt (ash tt -7)) (logior tt 61)))))))
      (/ (coerce (logxor tt (ash tt -14)) 'double-float) 4294967296d0))))

(setf *random*
      (lambda (n)
        (unless (and (realp n) (> n 0))
          (error "(random ~A): the argument must be a positive number" n))
        (let ((r (tirage-suivant)))
          (if (integerp n) (floor (* r n)) (* r n)))))

(defun graine (n)
  "Pose la graine de mulberry32."
  (setf *etat* (ldb (byte 32 0) n)))

;;; ------------------------------------------------------------------ conditions du banc

(defvar *etiquette* nil "Nom de la séquence que print-dialog aurait affiché.")

(defun print-dialog (seq)
  "Comme dans le banc : retient le nom de la séquence au lieu de l'écrire dans la fenêtre."
  (setf *etiquette* seq))

(defun oublier-flux-partages ()
  "Oublie les flux partagés (listes de propriétés), comme reset-shared dans le banc."
  (do-symbols (s :animots) (remprop s 'generator) (remprop s 'value-list)))

;;; ------------------------------------------------------------------ lecture de *out*

(defun evenements-de (score)
  "Les événements de la midi-score SCORE, du début à la fin, sans bouger son curseur."
  (let ((s (slot-value score 'score)))
    (append (loop for e = (SPrevEv s) then (midishare::ev-link e) while e collect e into l
                  finally (return (nreverse l)))
            (loop for e = (SNextEv s) then (midishare::ev-link e) while e collect e))))

(defun traduire (e)
  "L'événement E au format du banc : (type date valeurs…), mêmes champs que ses bouchons. La
durée d'une note est celle que lisent MidiShare et le Player : sans signe, sur 16 bits."
  (let ((d (midishare::ev-date e)))
    (case (evtype e)
      (#.typeNote (list "note" d (pitch e) (midishare::c-duration e) (vel e) (chan e) (port e)))
      (#.typeKeyOn (list "on" d (pitch e) (vel e) (chan e) (port e)))
      (#.typeKeyOff (list "off" d (pitch e) (vel e) (chan e) (port e)))
      (#.typePitchWheel (list "bend" d (bend e) (chan e) (port e)))
      (#.typeCtrlChange (list "cc" d (ctrl e) (midishare:MidiGetField e 1) (chan e) (port e)))
      (#.typeProgChange (list "pgm" d (pgm e) (chan e) (port e)))
      (#.typeTempo (list "tempo" d (tempo e)))
      (t (list (format nil "type~D" (evtype e)) d)))))

;;; ------------------------------------------------------------------ JSON

(defun json-nombre (x)
  (if (integerp x) (format nil "~D" x) (format nil "~,6F" (coerce x 'double-float))))

(defun json-chaine (s)
  (with-output-to-string (o)
    (write-char #\" o)
    (loop for c across (princ-to-string s)
          do (case c (#\" (write-string "\\\"" o)) (#\\ (write-string "\\\\" o)) (t (write-char c o))))
    (write-char #\" o)))

(defun json-partie (out etiquette evenements err)
  (format out "{\"label\":~A,\"error\":~A,\"events\":[~{~A~^,~}]}"
          (if etiquette (json-chaine etiquette) "null") (if err (json-chaine err) "null")
          (mapcar (lambda (ev)
                    (format nil "[~A~{,~A~}]" (json-chaine (first ev)) (mapcar #'json-nombre (rest ev))))
                  evenements)))

;;; ------------------------------------------------------------------ cas

(defun proteger-calcul (fonction)
  "Exécute un calcul, sorties muettes ; rend le message d'erreur éventuel."
  (let ((*standard-output* (make-broadcast-stream)))
    (handler-case (progn (funcall fonction) nil)
      (error (e) (princ-to-string e)))))

(defun champs (spec)
  (loop with debut = 0 for i = (position #\: spec :start debut)
        collect (subseq spec debut i) while i do (setf debut (1+ i))))

(defun partie (out err)
  (json-partie out *etiquette* (mapcar #'traduire (evenements-de *out*)) err))

(defun lancer-cas (spec out)
  (let* ((f (champs spec)) (genre (first f)))
    (format out "{\"case\":~A,\"parts\":[" (json-chaine spec))
    (cond
      ((string= genre "seq")
       (destructuring-bind (n g fin) (mapcar #'parse-integer (rest f))
         (graine g) (oublier-flux-partages) (init) (setf *etiquette* nil)
         (partie out (proteger-calcul
                      (lambda () (funcall (intern (format nil "SEQUENCE-~D" n) :animots) (g 0) (g fin)))))))
      ((string= genre "essai")
       (graine (parse-integer (third f))) (oublier-flux-partages) (init) (setf *etiquette* nil)
       (partie out (proteger-calcul (lambda () (funcall (intern (string-upcase (second f)) :animots))))))
      ((string= genre "parties")
       (destructuring-bind (g nombre) (mapcar #'parse-integer (rest f))
         (graine g) (oublier-flux-partages)
         (let ((gp (g-parties)))
           (dotimes (k nombre)
             (setf *etiquette* nil)
             (let ((err (proteger-calcul (lambda () (calcul-partie gp)))))
               (when (> k 0) (format out ","))
               (partie out err))))))
      (t (error "cas inconnu : ~A" spec)))
    (format out "]}")))

(let ((arguments (cdr sb-ext:*posix-argv*)))
  (with-open-file (out (first arguments) :direction :output :if-exists :supersede
                                         :external-format :utf-8)
    (format out "{\"cases\":[")
    (loop for spec in (rest arguments) for k from 0
          do (when (> k 0) (format out ","))
             (lancer-cas spec out))
    (format out "]}")
    (terpri out))
  (format *error-output* "erreurs attrapées par MidiShare émulé : ~D~%" midishare::*errors*)
  (sb-ext:exit :code 0))
