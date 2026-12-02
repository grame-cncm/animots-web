;;;; -*- coding: utf-8 -*-
;;;; Tests de l'émulation de la bibliothèque Player (lisp/emul/player.lisp) et de la chaîne de
;;;; Gerland qui l'utilise (player1 de 8Player.lisp, msh-seq-all-duration, msh-seq-duration),
;;;; sous SBCL, en horloge simulée.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-player.lisp
;;;; Chaque vérification imprime une ligne « ok » ou « ÉCHEC ». Code de sortie 0 si tout passe.
;;;; tests/lisp-chargement.test.js lance ce script (sauté sans SBCL).
;;;;
;;;; Les valeurs attendues viennent du source C++ du Player 2.14 (TTempoConverter en unités de
;;;; 10 µs, kEndScoreOffset de 10 ticks, typeScoreEnd, ChaseOff) et de player1 : dates divisées
;;;; par 10 (5 040 → 504 ticks par noire) et décalées d'un tick, durées réduites de 2 ticks.

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "charge-animots.lisp" *ici*)))
  (error (e)
    (format t "ÉCHEC du chargement :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :animots)

(declaim (sb-ext:muffle-conditions style-warning warning))

(defvar *echecs* 0)

(defmacro verifier (description &body corps)
  "Évalue CORPS ; imprime ok s'il rend vrai, ÉCHEC sinon (ou s'il signale une erreur)."
  `(let ((resultat (handler-case (progn ,@corps)
                     (error (c) (format t "  (erreur : ~A)~%" c) nil))))
     (format t "  ~:[ÉCHEC~;ok   ~] ~A~%" resultat ,description)
     (unless resultat (incf *echecs*))))

;;; La fenêtre du lecteur (2-Player-Window.lisp) n'existe pas sous SBCL : sa minuterie, qui
;;; écrit la position dans la fenêtre, est retirée. Le lecteur lui-même est inchangé.
(defun start-timer () nil)
(defun stop-timer () nil)
(defun print-dialog (seq) (declare (ignore seq)) nil)

(defvar *sortie* '() "Sortie MIDI recueillie : (date port octets…), la plus récente d'abord.")

(defun recueillir ()
  "Remet l'émulation à neuf, en horloge simulée à 0, la sortie MIDI recueillie dans *SORTIE*."
  (setf *sortie* '()
        *session-mf-player* nil)
  (midishare::reset-emulation)
  (midishare::simulated-clock 0)
  (setf midishare::*log* (make-broadcast-stream)
        midishare::*output* (lambda (date port octets)
                              (push (list* date port (coerce octets 'list)) *sortie*))))

(defun sortie () (reverse *sortie*))

(defun avancer (date) (midishare::advance-to date))

(defun maintenant () (midishare:MidiGetTime))

(defun note-seq (date dur &key (pitch 60) (vel 100) (ref 1))
  "Une note MidiShare, déjà aux unités du Player (ticks)."
  (let ((e (midi-new-ev typeNote)))
    (date e date) (pitch e pitch) (vel e vel) (chan e 0) (port e 0) (ref e ref)
    (midishare:MidiSetField e 2 dur)
    e))

(defun tempo-seq (date tempo)
  (let ((e (midi-new-ev typeTempo)))
    (date e date) (tempo e tempo) (ref e 1)
    e))

(defun seq-de (&rest evenements)
  (let ((s (midishare:MidiNewSeq)))
    (dolist (e evenements) (midishare:MidiAddSeq s e))
    s))

(defun ouvrir ()
  "Un lecteur connecté à MidiShare, comme open-msh-player."
  (let ((p (midishare:OpenPlayer "essai")))
    (midishare:MidiConnect p 0 1)
    p))

(defvar *etat* (midishare:MidiNewPlayerState))

(defun fin-de (p)
  "Fin de la partition : (date-ms mesure temps unité)."
  (midishare:GetEndScorePlayer p *etat*)
  (list (s-date *etat*) (s-bar *etat*) (s-beat *etat*) (s-unit *etat*)))

(defun etat-de (p)
  "État courant : (date-ms état tempo)."
  (midishare:GetStatePlayer p *etat*)
  (list (s-date *etat*) (s-state *etat*) (s-tempo *etat*)))

(defun partition-type ()
  "Partition de player1 : tempo 60 au tick 1, une note de 100 ticks au tick 1, à 504 par noire.
Dates en ms (TTempoConverter) : tick 1 à 0,99 ms (tempo 120 avant le tick 1), key-off au tick
101 à 199,40 ms, fin au tick 111 à 219,24 ms."
  (seq-de (tempo-seq 1 1000000) (note-seq 1 100)))

;;; ------------------------------------------------------------------ le Player seul

(format t "Player seul :~%")

(recueillir)
(let ((p (ouvrir)))
  (verifier "Version : 214" (= (midishare:Version) 214))
  (verifier "OpenPlayer rend un refnum et le lecteur est à l'arrêt"
    (and (>= p 1) (= (second (etat-de p)) kIdle)))
  (verifier "partition vide : fin à 10 ticks, 10 ms à 500 par noire, mesure 1 temps 1 unité 10"
    (equal (fin-de p) '(10 1 1 10)))
  (verifier "SetAllTrackPlayer accepte la partition à l'arrêt"
    (= (midishare:SetAllTrackPlayer p (partition-type) 504) PLAYERnoErr))
  (verifier "fin : tick 111 (dernier key-off + 10), 219 ms, mesure 1 temps 1 unité 111"
    (equal (fin-de p) '(219 1 1 111)))
  (avancer 1000)
  (midishare:StartPlayer p)
  (verifier "SetAllTrackPlayer est refusé pendant le jeu (PLAYERerrSequencer)"
    (= (midishare:SetAllTrackPlayer p (seq-de (note-seq 1 5000)) 504) PLAYERerrSequencer))
  (verifier "la partition refusée ne remplace pas l'ancienne" (equal (fin-de p) '(219 1 1 111)))
  (avancer 1100)
  (verifier "à 1100 ms : en jeu, tempo 60, date 98 ms (aller-retour ms → ticks → ms du C++)"
    (equal (etat-de p) (list 98 kPlaying 1000000)))
  (avancer 2000)
  (verifier "key-on à 1003 ms (tranches des ticks 0 et 1 à la même ms, déjà passée), key-off de vélocité 64 à 1200 ms"
    (equal (sortie) '((1003 0 144 60 100) (1200 0 128 60 64))))
  (verifier "l'événement typeScoreEnd revenu au lecteur l'arrête à la fin"
    (= (second (etat-de p)) kIdle))
  (verifier "à l'arrêt, la date courante est celle de la fin" (= (first (etat-de p)) 219))

  ;; StopPlayer pendant une note : ChaseOff
  (setf *sortie* '())
  (midishare:StartPlayer p)
  (avancer 2100)
  (midishare:StopPlayer p)
  (avancer 3000)
  (verifier "StopPlayer pendant la note envoie aussitôt son key-off (ChaseOff), puis plus rien"
    (and (equal (mapcar #'cddr (sortie)) '((144 60 100) (128 60 64)))
         (= (first (second (sortie))) 2101)))

  ;; PausePlayer, puis ContPlayer : pas de chasse, la note reprend où elle en était
  (setf *sortie* '())
  (midishare:StartPlayer p)
  (avancer 3100)
  (midishare:PausePlayer p)
  (avancer 3500)
  (verifier "PausePlayer : état kPause, aucun key-off envoyé"
    (and (= (second (etat-de p)) kPause) (= (length (sortie)) 1)))
  (midishare:ContPlayer p)
  (avancer 4000)
  (verifier "ContPlayer : le key-off arrive à sa place, 100 ms après la reprise"
    (let ((off (second (sortie))))
      (and off (equal (cddr off) '(128 60 64)) (<= 3598 (first off) 3602))))

  ;; muet
  (setf *sortie* '())
  (midishare:SetParamPlayer p 1 kMute kMuteOn)
  (verifier "GetParamPlayer : piste 1 muette" (= (midishare::GetParamPlayer p 1 kMute) kMuteOn))
  (midishare:StartPlayer p)
  (avancer 5000)
  (verifier "piste muette : rien ne sort, le lecteur s'arrête quand même à la fin"
    (and (null (sortie)) (= (second (etat-de p)) kIdle)))

  ;; durée négative : un unsigned short
  (verifier "note de durée -1 (player1 pour une durée de 14 ticks au plus) : key-off 65 535 ticks plus tard, fin à 65 025 ms"
    (and (= (midishare:SetAllTrackPlayer p (seq-de (note-seq 1 -1)) 504) PLAYERnoErr)
         (= (first (fin-de p)) 65025)))
  (midishare:ClosePlayer p)
  (verifier "ClosePlayer ferme l'application" (null (midishare::MidiGetName p))))

;;; ------------------------------------------------------------------ la chaîne de Gerland

(format t "Chaîne de Gerland (calcul-partie, player1, msh-seq-all-duration) :~%")

(verifier "sans lecteur, msh-seq-all-duration et msh-seq-duration rendent 0"
  (progn (setf *session-mf-player* nil)
         (and (= (msh-seq-all-duration) 0) (= (msh-seq-duration) 0))))

(defun evenements-de (score)
  "Les événements de la midi-score SCORE, du début à la fin."
  (let ((s (slot-value score 'score)))
    (append (loop for e = (SPrevEv s) then (midishare::ev-link e) while e collect e into l
                  finally (return (nreverse l)))
            (loop for e = (SNextEv s) then (midishare::ev-link e) while e collect e))))

(defvar *parties* 16)

(recueillir)
(setf *random-state* (sb-ext:seed-random-state 2013))
(let ((gp (g-parties))
      (bilan '()))
  (dotimes (k *parties*)
    (let ((*standard-output* (make-broadcast-stream)))
      (ignore-errors (calcul-partie gp)))
    (let* ((evs (evenements-de *out*))
           (fin (loop for e in evs
                      maximize (+ (midishare::ev-date e)
                                  (if (= (evtype e) typeNote) (midishare::c-duration e) 0))))
           (tempi (remove-duplicates (loop for e in evs when (= (evtype e) typeTempo) collect (tempo e))))
           (courtes (count-if (lambda (e) (and (= (evtype e) typeNote) (<= (midishare::c-duration e) 14))) evs))
           (t0 (progn (let ((*standard-output* (make-broadcast-stream))) (player)) (maintenant)))
           (en-jeu (= (second (etat-de *session-mf-player*)) kPlaying))
           (duree (msh-seq-all-duration)))
      (avancer (+ t0 duree 5))
      (push (list :en-jeu en-jeu :duree duree :fin fin :tempi tempi :courtes courtes
                  :arret (second (etat-de *session-mf-player*)) :courante (msh-seq-duration))
            bilan)))
  (setf bilan (nreverse bilan))
  (flet ((tous (cle test) (every (lambda (b) (funcall test (getf b cle))) bilan)))
    (verifier (format nil "~D parties : chacune est acceptée par le lecteur et jouée" *parties*)
      (tous :en-jeu #'identity))
    (verifier "chaque partie s'arrête seule, *end-margin* (50 ms) avant msh-seq-all-duration"
      (and (= *end-margin* 50)
           (tous :arret (lambda (s) (= s kIdle)))
           (every (lambda (b) (= (+ (getf b :courante) *end-margin*) (getf b :duree))) bilan)))
    (verifier "au tempo 60, msh-seq-all-duration = fin de *out* (5 040 par noire) + 60 à 80 ms"
      (every (lambda (b)
               (or (not (equal (getf b :tempi) '(1000000)))
                   (<= 60 (- (getf b :duree) (/ (getf b :fin) 5.04)) 80)))
             bilan))
    ;; Solde par port, canal et hauteur : un key-on de vélocité non nulle ouvre, un key-off ou
    ;; un key-on de vélocité nulle ferme. *out* a aussi ses propres key-on et key-off, et il
    ;; commence et finit par un repère de hauteur 0 et de vélocité 0 (key-on, key-off), écarté.
    (verifier "chaque key-on a son key-off, sur le même port, le même canal et la même hauteur"
      (let ((solde (make-hash-table :test #'equal)) (on 0))
        (dolist (o (sortie))
          (let ((statut (logand (third o) #xf0))
                (cle (list (second o) (logand (third o) #x0f) (fourth o))))
            (cond ((and (= statut #x90) (> (fifth o) 0)) (incf on) (incf (gethash cle solde 0)))
                  ((and (member statut '(#x80 #x90)) (not (and (= (fourth o) 0) (= (fifth o) 0))))
                   (decf (gethash cle solde 0))))))
        (and (> on 0) (loop for v being the hash-values of solde always (zerop v)))))
    (verifier "aucune erreur attrapée par MidiShare émulé" (= midishare::*errors* 0))
    (format t "  (notes de 14 ticks au plus, que player1 rendrait longues de 65 535 ticks : ~D)~%"
            (reduce #'+ bilan :key (lambda (b) (getf b :courtes))))))

(format t "~D échecs.~%" *echecs*)
(sb-ext:exit :code (if (zerop *echecs*) 0 1))
