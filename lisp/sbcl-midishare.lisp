;;;; -*- coding: utf-8 -*-
;;;; Tests unitaires de l'émulation de MidiShare (lisp/emul/midishare.lisp), sous SBCL.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-midishare.lisp
;;;; Chaque vérification imprime une ligne « ok » ou « ÉCHEC ». Code de sortie 0 si tout passe.
;;;; tests/lisp-chargement.test.js lance ce script (sauté sans SBCL).
;;;;
;;;; Les valeurs attendues viennent du source C de MidiShare (msEvents.c, msSeq.c, msHandler.c,
;;;; msSorter.c, msTasks.c, EventToMidiStream.c) et de la disposition i386 de 2013 (durée de
;;;; note sur 16 bits, lue avec son signe par l'interface CFFI).

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "emul/paquets.lisp" *ici*) :external-format :utf-8)
      (load (merge-pathnames "emul/midishare.lisp" *ici*) :external-format :utf-8))
  (error (e)
    (format t "ÉCHEC du chargement de l'émulation :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :midishare)

(defvar *echecs* 0)

(defmacro verifier (description &body corps)
  "Évalue CORPS ; imprime ok s'il rend vrai, ÉCHEC sinon (ou s'il signale une erreur)."
  `(let ((resultat (handler-case (progn ,@corps)
                     (error (c) (format t "  (erreur : ~A)~%" c) nil))))
     (format t "  ~:[ÉCHEC~;ok   ~] ~A~%" resultat ,description)
     (unless resultat (incf *echecs*))))

(defun note* (&key (date 0) (pitch 60) (vel 100) (dur 250) (chan 0) (port 0))
  "Une note MidiShare."
  (let ((e (MidiNewEv typeNote)))
    (date e date) (pitch e pitch) (vel e vel) (dur e dur) (chan e chan) (port e port)
    e))

(defun ev* (type &key (date 0) (chan 0) (port 0) champs)
  "Un événement de TYPE, avec ses CHAMPS posés par MidiSetField."
  (let ((e (MidiNewEv type)))
    (date e date) (chan e chan) (port e port)
    (loop for v in champs for i from 0 do (MidiSetField e i v))
    e))

(defun seq-dates (s)
  "Dates des événements de la séquence S, dans l'ordre."
  (loop for e = (firstEv s) then (link e) while e collect (date e)))

(defmacro avec-essai ((&key (debut 0)) &body corps)
  "Exécute CORPS sur une émulation remise à neuf, en horloge simulée à la date DEBUT, en
recueillant la sortie dans la variable SORTIE : liste de (date port octets…)."
  `(let ((sortie '())
         (*journal* (make-broadcast-stream)))
     (reinitialiser)
     (horloge-simulee ,debut)
     (let ((*sortie* (lambda (date port octets)
                       (push (list* date port (coerce octets 'list)) sortie))))
       (flet ((sortie () (reverse sortie)))
         (declare (ignorable #'sortie))
         ,@corps))))

(format t "Émulation de MidiShare :~%")

;;; ------------------------------------------------------------------ événements et champs

(verifier "MidiNewEv : un événement neuf a la date 0, le refnum 255, port et canal 0"
  (let ((e (MidiNewEv typeNote)))
    (and (= 0 (date e)) (= 255 (ref e)) (= 0 (port e)) (= 0 (chan e))
         (= 3 (MidiCountFields e)) (equal '(0 0 0) (fieldsList e)))))

(verifier "MidiNewEv refuse un type réservé (152 à 254), accepte typeDead"
  (and (null (MidiNewEv 152)) (null (MidiNewEv 200)) (null (MidiNewEv 254))
       (MidiNewEv typedead) (= 4 (MidiCountFields (MidiNewEv typedead)))))

(verifier "nombre de champs par type (InitCountFieldsMth)"
  (equal (mapcar (lambda (ty) (MidiCountFields (MidiNewEv ty)))
                 (list typeNote typeKeyOn typeCtrlChange typeProgChange typePitchWheel
                       typeSongSel typeClock typeSysEx typePrivate typeProcess typeQFrame
                       typeCtrl14b typeSeqNum typeTextual typeEndTrack typeTempo
                       typeSMPTEOffset typeTimeSign typeKeySign typeRcvAlarm typeApplAlarm))
         '(3 2 2 1 2 1 0 0 4 4 2 2 1 0 0 1 6 4 2 0 1)))

(verifier "note : pitch et vel sur un octet, tronqués comme en C"
  (let ((e (note* :pitch 300 :vel 127)))
    (and (= 44 (pitch e)) (= 127 (vel e)) (= 44 (MidiGetField e 0)) (= 127 (MidiGetField e 1)))))

(verifier "note : durée sur 16 bits, signée pour l'accesseur dur (CFFI), sans signe pour GetField (C)"
  (let ((e (note* :dur 40000)))
    (and (= -25536 (dur e)) (= 40000 (MidiGetField e 2))
         (progn (MidiSetField e 2 70000) (= 4464 (dur e))))))

(verifier "note : GetField rend la durée pour tout index à partir de 2 (GetFSmallEv)"
  (let ((e (note* :dur 480)))
    (and (= 480 (MidiGetField e 2)) (= 480 (MidiGetField e 7)))))

(verifier "contrôleur : ctrl et valint sont les champs 0 et 1"
  (let ((e (ev* typeCtrlChange :champs '(7 100))))
    (and (= 7 (ctrl e)) (= 100 (valint e)) (= 7 (pitch e)) (= 100 (vel e)))))

(verifier "pitch-bend : bend 0 donne lsb 0, msb 64 ; bend -8192 et 8191 aux bornes"
  (let ((e (MidiNewEv typePitchWheel)))
    (and (progn (bend e 0) (and (= 0 (pitch e)) (= 64 (vel e)) (= 0 (bend e))))
         (progn (bend e -8192) (and (= 0 (pitch e)) (= 0 (vel e)) (= -8192 (bend e))))
         (progn (bend e 8191) (and (= 127 (pitch e)) (= 127 (vel e)) (= 8191 (bend e)))))))

(verifier "paramètres 14 bits : deux shorts signés ; un index hors champ rend 0"
  (let ((e (ev* typeCtrl14b :champs '(-1 300))))
    (and (= -1 (MidiGetField e 0)) (= 300 (MidiGetField e 1)) (= 0 (MidiGetField e 2)))))

(verifier "tempo : long de 32 bits, lu pour tout index, écrit pour l'index 0 seulement"
  (let ((e (ev* typeTempo :champs '(500000 1234))))
    (and (= 500000 (tempo e)) (= 500000 (MidiGetField e 3)))))

(verifier "décalage SMPTE : chaque écriture ajoute ses bits par un OU (SetFSMPTEOffset)"
  (let ((e (MidiNewEv typeSMPTEOffset)))
    (MidiSetField e 1 3)
    (MidiSetField e 1 4)
    (MidiSetField e 2 10)
    (and (= 7 (MidiGetField e 1)) (= 10 (MidiGetField e 2)) (= 0 (MidiGetField e 0)))))

(verifier "sysex : champs ajoutés un à un, index hors champ ignoré ou lu 0"
  (let ((e (MidiNewEv typeSysEx)))
    (dotimes (i 20) (MidiAddField e (+ i 250)))
    (MidiSetField e 25 9)
    (and (= 20 (MidiCountFields e)) (= 250 (MidiGetField e 0)) (= 13 (MidiGetField e 19))
         (= 0 (MidiGetField e 25)))))

(verifier "texte : text écrit et relit les caractères"
  (let ((e (MidiNewEv typeTextual)))
    (text e "Animots")
    (string= "Animots" (text e))))

(verifier "événement privé et tâche : 4 valeurs quelconques"
  (let ((e (ev* typePrivate :champs (list 'a "b" 3 #'car))))
    (and (eq 'a (MidiGetField e 0)) (string= "b" (MidiGetField e 1)) (= 0 (MidiGetField e 4)))))

(verifier "AddField n'a d'effet que sur les événements longs"
  (let ((e (note* :pitch 60)))
    (MidiAddField e 99)
    (and (= 3 (MidiCountFields e)) (= 60 (pitch e)))))

(verifier "MidiCopyEv : copie indépendante, link compris (*copy = *ev)"
  (let* ((a (note* :pitch 60)) (b (note* :pitch 62)))
    (link a b)
    (let ((c (MidiCopyEv a)) (s (MidiNewEv typeSysEx)))
      (MidiAddField s 1)
      (pitch c 70)
      (let ((s2 (MidiCopyEv s)))
        (MidiAddField s2 2)
        (and (eq b (link c)) (= 60 (pitch a)) (= 70 (pitch c))
             (= 1 (MidiCountFields s)) (= 2 (MidiCountFields s2)))))))

(verifier "date sur 32 bits sans signe"
  (let ((e (note* :date -1)))
    (= #xFFFFFFFF (date e))))

;;; ------------------------------------------------------------------ séquences

(verifier "MidiAddSeq range par date, après les événements de même date"
  (let ((s (MidiNewSeq)) (evs '()))
    (dolist (d '(10 5 10 7 20 10))
      (let ((e (note* :date d :pitch (length evs))))
        (push e evs)
        (MidiAddSeq s e)))
    (and (equal '(5 7 10 10 10 20) (seq-dates s))
         (equal '(1 3 0 2 5 4)
                (loop for e = (firstEv s) then (link e) while e collect (pitch e)))
         (= 20 (date (lastEv s))))))

(verifier "MidiApplySeq visite dans l'ordre ; MidiClearSeq vide la séquence"
  (let ((s (MidiNewSeq)) (vus '()))
    (dolist (d '(3 1 2)) (MidiAddSeq s (note* :date d)))
    (MidiApplySeq s (lambda (e) (push (date e) vus)))
    (MidiClearSeq s)
    (and (equal '(1 2 3) (reverse vus)) (null (firstEv s)) (null (lastEv s)))))

;;; ------------------------------------------------------------------ applications et connexions

(verifier "MidiOpen, MidiConnect, MidiIsConnected, MidiClose"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")))
      (MidiConnect a b -1)
      (and (= 1 a) (= 2 b) (= 3 (MidiCountAppls)) (= 1 (MidiIsConnected a b))
           (= 0 (MidiIsConnected b a)) (= b (MidiGetNamedAppl "b"))
           (progn (MidiClose b) (and (= 0 (MidiIsConnected a b)) (= 2 (MidiCountAppls))))
           (= b (MidiOpen "c"))))))

(verifier "alarme de contexte : ouverture et connexion signalées avec (refnum × 65536) + code"
  (avec-essai ()
    (let* ((codes '()) (a (MidiOpen "a")))
      (MidiSetApplAlarm a (lambda (ref code) (declare (ignore ref)) (push code codes)))
      (let ((b (MidiOpen "b")))
        (MidiConnect a b 1)
        (equal (reverse codes) (list (+ (* b 65536) MIDIOpenAppl)
                                     (+ (* a 65536) MIDIChgConnect)))))))

;;; ------------------------------------------------------------------ ordonnanceur

(verifier "distribution à la date de chaque événement, à date égale dans l'ordre d'envoi"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")))
      (MidiConnect a b 1)
      (loop for d in '(30 10 20 10) for p from 60
            do (MidiSendAt a (note* :pitch p) d))
      (avancer-jusqua 15)
      (let ((n15 (MidiCountEvs b)))
        (avancer-jusqua 40)
        (and (= 2 n15)
             (equal '((10 . 61) (10 . 63) (20 . 62) (30 . 60))
                    (loop for e = (MidiGetEv b) while e collect (cons (date e) (pitch e))))
             (= 40 (MidiGetTime))
             (= 1 (ref (progn (MidiSendAt a (note*) 50) (avancer 20) (MidiGetEv b))))
             (= 60 (MidiGetTime)))))))

(verifier "un événement en retard part au tic suivant, avant ceux déjà prévus pour ce tic"
  (avec-essai (:debut 100)
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")))
      (MidiConnect a b 1)
      (MidiSendAt a (note* :pitch 1) 101)
      (MidiSendIm a (note* :pitch 2))
      (MidiSendAt a (note* :pitch 3) 50)
      (avancer-jusqua 101)
      (equal '((2 . 100) (3 . 50) (1 . 101))
             (loop for e = (MidiGetEv b) while e collect (cons (pitch e) (date e)))))))

(verifier "filtre : canal vérifié jusqu'au pitch-bend seulement, port et type toujours"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")) (f (MidiNewFilter)))
      (MidiAcceptPort f 0 1)
      (MidiAcceptChan f 3 1)
      (dolist (ty (list typeNote typeCtrlChange typeSysEx)) (MidiAcceptType f ty 1))
      (MidiSetFilter b f)
      (MidiConnect a b 1)
      (MidiSendIm a (note* :chan 3 :pitch 1))
      (MidiSendIm a (note* :chan 2 :pitch 2))
      (MidiSendIm a (ev* typeSysEx :chan 2))
      (MidiSendIm a (ev* typeProgChange :chan 3))
      (MidiSendIm a (note* :chan 3 :port 1 :pitch 3))
      (avancer 1)
      (equal (list (cons typeNote 1) (cons typeSysEx 0))
             (loop for e = (MidiGetEv b) while e collect (cons (evtype e) (pitch e)))))))

(verifier "chaque destination reçoit sa copie ; l'original n'est pas modifié"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")) (c (MidiOpen "c")) (e (note* :pitch 5)))
      (MidiConnect a b 1)
      (MidiConnect a c 1)
      (MidiSendIm a e)
      (avancer 1)
      (let ((eb (MidiGetEv b)) (ec (MidiGetEv c)))
        (and eb ec (not (eq eb ec)) (not (eq eb e)) (= 5 (pitch eb)) (= 5 (pitch ec)))))))

(verifier "alarme de réception : une fois par tic, après tous les événements du tic"
  (avec-essai ()
    (let* ((a (MidiOpen "a")) (b (MidiOpen "b")) (appels '()))
      (MidiConnect a b 1)
      (MidiSetRcvAlarm b (lambda (ref) (push (list ref (MidiGetTime) (MidiCountEvs ref)) appels)
                           (MidiFlushEvs ref)))
      (MidiSendAt a (note*) 10)
      (MidiSendAt a (note*) 10)
      (MidiSendAt a (note*) 12)
      (avancer-jusqua 20)
      (equal (reverse appels) (list (list b 10 2) (list b 12 1))))))

(verifier "événement privé : déposé chez l'application elle-même, sans connexion"
  (avec-essai ()
    (let ((a (MidiOpen "a")))
      (MidiSendIm a (ev* typePrivate :champs '(42)))
      (avancer 1)
      (= 42 (MidiGetField (MidiGetEv a) 0)))))

;;; ------------------------------------------------------------------ tâches

(verifier "MidiTask : appelée à sa date avec (date refnum a1 a2 a3) ; MidiGetTime y vaut la date"
  (avec-essai ()
    (let* ((a (MidiOpen "a")) (appels '()))
      (MidiTask (lambda (date ref a1 a2 a3) (push (list date ref a1 a2 a3 (MidiGetTime)) appels))
                50 a 'x 2 "z")
      (avancer-jusqua 49)
      (let ((avant (copy-list appels)))
        (avancer-jusqua 60)
        (and (null avant) (equal appels (list (list 50 a 'x 2 "z" 50))))))))

(verifier "MidiForgetTask : la tâche oubliée n'est pas appelée"
  (avec-essai ()
    (let* ((a (MidiOpen "a")) (appelee nil)
           (tache (MidiTask (lambda (&rest r) (declare (ignore r)) (setf appelee t)) 10 a 0 0 0)))
      (MidiForgetTask tache)
      (avancer-jusqua 20)
      (and (not appelee) (= typedead (evtype tache))))))

(verifier "MidiDTask : déposée à sa date, exécutée par MidiExec1DTask ; field 1 = a1"
  (avec-essai ()
    (let* ((a (MidiOpen "a")) (appels '())
           (tache (MidiDTask (lambda (date ref a1 a2 a3) (push (list date ref a1 a2 a3) appels))
                             30 a 7 0 0)))
      (avancer-jusqua 29)
      (let ((n29 (MidiCountDTasks a)))
        (avancer-jusqua 30)
        (let ((n30 (MidiCountDTasks a)))
          (MidiExec1DTask a)
          (and (= 0 n29) (= 1 n30) (= 0 (MidiCountDTasks a)) (= 7 (MidiGetField tache 1))
               (equal appels (list (list 30 a 7 0 0)))))))))

(verifier "une tâche peut planifier : MidiSendIm dans une tâche part au tic suivant"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")))
      (MidiConnect a b 1)
      (MidiTask (lambda (&rest r) (declare (ignore r)) (MidiSendIm a (note*))) 10 a 0 0 0)
      (avancer-jusqua 20)
      (= 10 (date (MidiGetEv b))))))

(verifier "une erreur dans une tâche est comptée, et l'horloge continue"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")) (avant *erreurs*))
      (MidiConnect a b 1)
      (MidiTask (lambda (&rest r) (declare (ignore r)) (error "essai")) 10 a 0 0 0)
      (MidiSendAt a (note*) 11)
      (avancer-jusqua 20)
      (and (= (1+ avant) *erreurs*) (= 1 (MidiCountEvs b))))))

;;; ------------------------------------------------------------------ pilote de sortie

(verifier "note vers MidiShare : key-on, puis key-on de vélocité nulle après sa durée"
  (avec-essai ()
    (let ((a (MidiOpen "a")))
      (MidiConnect a 0 1)
      (MidiSendAt a (note* :pitch 60 :vel 100 :dur 250 :chan 1 :port 1) 1000)
      (avancer-jusqua 2000)
      (equal (sortie) '((1000 1 #x91 60 100) (1250 1 #x91 60 0))))))

(verifier "note de durée 40000 : le pilote lit la durée sans signe (fin à date + 40000)"
  (avec-essai ()
    (let ((a (MidiOpen "a")))
      (MidiConnect a 0 1)
      (MidiSendAt a (note* :pitch 60 :dur 40000) 1000)
      (avancer-jusqua 100000)
      (equal (sortie) '((1000 0 #x90 60 100) (41000 0 #x90 60 0))))))

(verifier "note de durée 70000 : tronquée à 16 bits, elle finit à date + 4464"
  (avec-essai ()
    (let ((a (MidiOpen "a")))
      (MidiConnect a 0 1)
      (MidiSendAt a (note* :pitch 60 :dur 70000) 1000)
      (avancer-jusqua 100000)
      (equal (sortie) '((1000 0 #x90 60 100) (5464 0 #x90 60 0))))))

(verifier "traduction en octets : contrôleur, programme, pitch-bend, sysex, NRPN"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (pb (MidiNewEv typePitchWheel)) (sx (MidiNewEv typeSysEx)))
      (MidiConnect a 0 1)
      (bend pb 0)
      (chan pb 2)
      (fields sx '(1 2 3))
      (MidiSendIm a (ev* typeCtrlChange :chan 1 :champs '(7 100)))
      (MidiSendIm a (ev* typeProgChange :chan 1 :champs '(5)))
      (MidiSendIm a pb)
      (MidiSendIm a sx)
      (MidiSendIm a (ev* typeNonRegParam :champs '(200 1000)))
      (MidiSendIm a (ev* typeTempo :champs '(500000)))
      (avancer 1)
      (equal (mapcar #'cddr (sortie))
             '((#xB1 7 100) (#xC1 5) (#xE2 0 64) (#xF0 1 2 3 #xF7)
               (#xB0 99 1) (#xB0 98 72) (#xB0 6 7) (#xB0 38 104))))))

(verifier "MidiShare (0) ne renvoie pas vers ses destinations ce qu'il reçoit"
  (avec-essai ()
    (let ((a (MidiOpen "a")) (b (MidiOpen "b")))
      (MidiConnect a 0 1)
      (MidiConnect 0 b 1)
      (MidiSendIm a (note*))
      (avancer 1)
      (and (= 0 (MidiCountEvs b)) (= 1 (length (sortie)))))))

(verifier "entrée : un événement envoyé par MidiShare (0) va à ses destinations"
  (avec-essai ()
    (let ((b (MidiOpen "b")))
      (MidiConnect 0 b 1)
      (MidiSendIm 0 (note* :pitch 64))
      (avancer 1)
      (= 64 (pitch (MidiGetEv b))))))

;;; ------------------------------------------------------------------ horloge réelle

(verifier "horloge réelle : la note sort à sa date, sa fin 20 ms plus tard"
  (let ((sortie '()) (verrou (sb-thread:make-mutex)))
    (reinitialiser)
    (horloge-reelle)
    ;; *sortie* est appelée par le processus de l'horloge : on la pose (setf), un let ne
    ;; vaudrait que dans ce processus-ci.
    (setf *sortie* (lambda (date port octets)
                     (sb-thread:with-mutex (verrou)
                       (push (list date (temps-reel) port (coerce octets 'list)) sortie))))
    (let ((a (MidiOpen "a")))
      (MidiConnect a 0 1)
      (let ((d (+ (MidiGetTime) 30)))
        (MidiSendAt a (note* :dur 20) d)
        (loop repeat 200 until (= 2 (length sortie)) do (sleep 0.005))
        (arreter-horloge)
        (let ((s (reverse sortie)))
          (and (= 2 (length s))
               (= d (first (first s))) (= (+ d 20) (first (second s)))
               ;; jamais en avance sur sa date
               (every (lambda (x) (>= (second x) (first x))) s)
               (progn (setf *sortie* nil) t)))))))

(reinitialiser)
(format t "~D échec~:P.~%" *echecs*)
(sb-ext:exit :code (if (zerop *echecs*) 0 1))
