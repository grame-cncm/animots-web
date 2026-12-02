;;;; -*- coding: utf-8 -*-
;;;; Essai réel du pilote CoreMIDI (lisp/emul/coremidi.lisp) sous SBCL, piloté par
;;;; validation/coremidi-essai.js, qui écoute les messages reçus.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-coremidi.lisp [--noms "A,B"] [--cibles "IAC Bus 1,IAC Bus 2"]
;;;;                [--avance MS] [--nombre N] [--pas MS] [--charge 1]
;;;;
;;;; Déroulement, sur la sortie standard, une ligne par étape, champs séparés par des tabulations :
;;;;  1. ouvre le pilote (sources virtuelles NOMS, ou destinations existantes CIBLES), puis écrit
;;;;     « prêt », suivi du nom de chaque port ;
;;;;  2. attend une ligne sur l'entrée standard (le moniteur s'est branché) ;
;;;;  3. envoie N messages par MidiShare (MidiSendAt, horloge réelle), un tous les PAS ms, en
;;;;     alternant les ports 0 et 1, et écrit pour chacun « prévu », le port, l'instant prévu en
;;;;     nanosecondes de CLOCK_MONOTONIC_RAW (l'horloge de process.hrtime) et les octets ;
;;;;  4. attend la fin, écrit « fin », le nombre d'erreurs attrapées et de messages envoyés.
;;;;
;;;; Avec --charge, un autre fil alloue sans cesse pendant l'envoi : le ramasse-miettes retarde
;;;; alors l'horloge de l'émulation, ce que l'avance doit absorber.
;;;;
;;;; Les messages sont muets : key-off et key-on de vélocité nulle. Aucun instrument qui
;;;; écouterait ces ports ne joue.

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "emul/paquets.lisp" *ici*) :external-format :utf-8)
      (load (merge-pathnames "emul/midishare.lisp" *ici*) :external-format :utf-8)
      (load (merge-pathnames "emul/coremidi.lisp" *ici*) :external-format :utf-8))
  (error (e)
    (format t "ÉCHEC du chargement :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :midishare)

(declaim (sb-ext:muffle-conditions style-warning warning))

(define-c %clock-gettime-nsec "clock_gettime_nsec_np" "libSystem" :u64 (clock :u32))

(defconstant +clock-monotonic-raw+ 4
  "CLOCK_MONOTONIC_RAW de macOS (mach_continuous_time), l'horloge de process.hrtime.")

(defun ns-monotonique (date)
  "Instant où l'horloge réelle de l'émulation atteint DATE, en nanosecondes de CLOCK_MONOTONIC_RAW.
Cette horloge compte les mises en veille, contrairement à mach_absolute_time : leur écart est
mesuré au même moment. (CLOCK_MONOTONIC, elle, en diffère de quelques secondes.)"
  (let* ((hote (host-time->ns (%mach-absolute-time)))
         (mono (%clock-gettime-nsec +clock-monotonic-raw+)))
    (+ (host-time->ns (date->host-time date)) (- mono hote))))

(defun option (nom defaut)
  (let ((reste (member nom (cdr sb-ext:*posix-argv*) :test #'string=)))
    (if reste (second reste) defaut)))

(defun liste (chaine)
  (and chaine (loop with debut = 0 for i = (position #\, chaine :start debut)
                    collect (string-trim " " (subseq chaine debut i))
                    while i do (setf debut (1+ i)))))

(defun ligne (&rest champs)
  (format t "~{~A~^	~}~%" champs)
  (finish-output))

(let* ((noms (or (liste (option "--noms" nil)) '("Animots essai A" "Animots essai B")))
       (cibles (liste (option "--cibles" nil)))
       (avance (parse-integer (option "--avance" "0")))
       (nombre (parse-integer (option "--nombre" "40")))
       (pas (parse-integer (option "--pas" "25")))
       (charge (option "--charge" nil))
       (arret nil))
  (setf *log* *error-output*)
  (let ((ports (handler-case (coremidi-open :names noms :targets cibles :advance avance
                                            :client-name "Animots essai")
                 (error (e) (ligne "erreur" e) (sb-ext:exit :code 1)))))
    (apply #'ligne "prêt" ports))
  (read-line *standard-input* nil)
  (let* ((ref (MidiOpen "essai"))
         (debut (+ (MidiGetTime) 300))
         (fin (+ debut (* nombre pas))))
    (MidiConnect ref 0 1)
    (when charge
      (sb-thread:make-thread
       (lambda ()
         (let ((garde '()))
           (loop until arret
                 do (push (make-array 200000) garde)
                    (when (> (length garde) 20) (setf garde '())))))
       :name "charge"))
    (dotimes (k nombre)
      (let* ((date (+ debut (* k pas)))
             (port (mod k 2))
             (chan (mod k 16))
             (pitch (+ 40 (mod k 80)))
             (e (MidiNewEv (if (evenp (floor k 2)) typeKeyOff typeKeyOn))))
        (date e date) (port e port) (chan e chan) (pitch e pitch) (vel e 0)
        (ligne "prévu" port (ns-monotonique date)
               (format nil "~{~2,'0X~^ ~}"
                       (list (+ (if (= (evtype e) typeKeyOff) #x80 #x90) chan) pitch 0)))
        (MidiSendAt ref e date)))
    (loop while (< (MidiGetTime) (+ fin avance 300)) do (sleep 0.05))
    (setf arret t)
    (ligne "fin" *errors* *coremidi-sent*)
    (MidiClose ref)
    (coremidi-close)
    (stop-clock)
    (sb-ext:exit :code 0)))
