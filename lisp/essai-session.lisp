;;;; -*- coding: utf-8 -*-
;;;; Essai d'une session de Gerland : sortie MIDI, journal de surveillance, bilan.
;;;;
;;;; Commun à LispWorks (lisp/lance-gerland.lisp) et à SBCL (lisp/sbcl-session.lisp). Il faut
;;;; avoir chargé charge-animots.lisp. demarrer-essai ouvre la sortie, ouvre le journal, puis
;;;; appelle restart-function, la fonction que l'image de 2013 appelait à son démarrage :
;;;; open-play-session (fenêtre de commande, générateur de parties), puis le bouton Start.
;;;; Gerland enchaîne alors ses parties de lui-même, par ses minuteries.
;;;;
;;;; Le journal (out/essai-AAAAMMJJ-HHMMSS.log) reçoit une ligne par période : temps écoulé,
;;;; parties jouées, tas, retard de l'horloge MidiShare, erreurs attrapées, partitions refusées
;;;; par le lecteur, messages MIDI, notes tenues. Les lignes « ATTENTION » du noyau MidiShare y sont aussi écrites. arreter-essai
;;;; arrête Gerland et écrit le bilan.

(in-package :animots)

(defvar *essai-journal* nil "Flot du journal d'essai, ou NIL.")
(defvar *essai-chemin* nil "Chemin du journal d'essai.")
(defvar *essai-debut* 0 "Heure de début de l'essai (temps universel, en secondes).")
(defvar *essai-minuterie* nil "Minuterie du rapport périodique.")
(defvar *essai-log-initial* nil "midishare::*log* avant l'essai, rendu à la fin.")
(defvar *essai-tas* '()
  "Mesures du tas des rapports périodiques : (secondes écoulées . octets), la plus récente
d'abord. La mesure du démarrage n'y est pas : elle compte encore les déchets du chargement.")
(defvar *essai-retard-max* 0 "Plus grand retard d'un tic de l'horloge depuis le début (ms).")
(defvar *essai-tics* 0 "Tics traités par l'horloge depuis le début.")
(defvar *essai-tics-en-retard* 0 "Tics traités plus de 2 ms en retard depuis le début.")
(defvar *essai-messages* 0 "Messages MIDI envoyés au pilote depuis le début.")
(defvar *essai-notes* (make-hash-table :test #'equal)
  "Notes tenues : (port canal hauteur) → nombre de key-on sans key-off.")
(defvar *essai-pilote* nil "Pilote réel derrière le compteur, ou NIL (sortie muette).")
(defvar *essai-refus-initial* 0 "midishare::*refused-scores* au début de l'essai.")

(defun partitions-refusees ()
  "Partitions refusées par le lecteur depuis le début de l'essai. Chacune donne un silence de la
durée de la partie précédente : la minuterie de next-sequence a expiré avant que le lecteur
s'arrête (midishare::*refused-scores*)."
  (- midishare::*refused-scores* *essai-refus-initial*))

;;; ------------------------------------------------------------------ outils

(defun horodatage (&optional (temps (get-universal-time)) (separateurs t))
  "TEMPS sous la forme AAAA-MM-JJ HH:MM:SS, ou AAAAMMJJ-HHMMSS sans SEPARATEURS."
  (multiple-value-bind (s mn h j mo a) (decode-universal-time temps)
    (if separateurs
        (format nil "~4,'0D-~2,'0D-~2,'0D ~2,'0D:~2,'0D:~2,'0D" a mo j h mn s)
        (format nil "~4,'0D~2,'0D~2,'0D-~2,'0D~2,'0D~2,'0D" a mo j h mn s))))

(defun duree-hms (secondes)
  "SECONDES sous la forme H:MM:SS."
  (multiple-value-bind (h r) (floor (round secondes) 3600)
    (multiple-value-bind (mn s) (floor r 60)
      (format nil "~D:~2,'0D:~2,'0D" h mn s))))

(defun mo (octets) (format nil "~,1F Mo" (/ octets 1048576)))

(defun ecrire-journal (format &rest args)
  "Écrit une ligne au journal d'essai, et à la sortie standard."
  (let ((ligne (apply #'format nil format args)))
    (when *essai-journal*
      (write-line ligne *essai-journal*)
      (finish-output *essai-journal*))
    (write-line ligne *standard-output*)
    (finish-output *standard-output*)))

;;; ------------------------------------------------------------------ sortie MIDI

(defun compter-message (octets)
  "Compte un message MIDI et suit les notes tenues."
  (incf *essai-messages*)
  (when (>= (length octets) 3)
    (let ((statut (logand (aref octets 0) #xF0))
          (cle (list 0 (logand (aref octets 0) #x0F) (aref octets 1))))
      (cond ((and (= statut #x90) (> (aref octets 2) 0)) (incf (gethash cle *essai-notes* 0)))
            ((or (= statut #x80) (= statut #x90))
             (when (> (gethash cle *essai-notes* 0) 0) (decf (gethash cle *essai-notes*))))))))

(defun pilote-essai (date port octets)
  "Pilote de MidiShare pendant l'essai : compte, puis passe au pilote réel s'il y en a un."
  (compter-message octets)
  (when *essai-pilote* (funcall *essai-pilote* date port octets)))

(defun notes-tenues ()
  "Nombre de notes jouées et pas encore relâchées."
  (loop for n being the hash-values of *essai-notes* sum n))

;;; ------------------------------------------------------------------ rapport

(defun rapport-essai ()
  "Écrit la ligne périodique du journal."
  (multiple-value-bind (tics retard en-retard) (midishare::reset-lateness)
    (incf *essai-tics* tics)
    (incf *essai-tics-en-retard* en-retard)
    (setf *essai-retard-max* (max *essai-retard-max* retard))
    (let ((ecoule (- (get-universal-time) *essai-debut*))
          (tas (heap-bytes)))
      (push (cons ecoule tas) *essai-tas*)
      (ecrire-journal "~A  +~A  parties ~D  tas ~A~@[ (génération 2 : ~A)~]  retard max ~D ms (tics > 2 ms : ~D sur ~D)  erreurs ~D  refus ~D  messages ~D  notes tenues ~D"
                      (horodatage) (duree-hms ecoule) *log-session-num* (mo tas)
                      (let ((g2 (old-generation-bytes))) (and g2 (mo g2)))
                      retard en-retard tics
                      midishare::*errors* (partitions-refusees) *essai-messages* (notes-tenues)))))

(defun rapport-essai-protege ()
  "Le rapport, sans qu'une erreur arrête la minuterie."
  (handler-case (rapport-essai)
    (error (e) (ignore-errors (ecrire-journal ";; ATTENTION essai : rapport impossible : ~A" e)))))

;;; ------------------------------------------------------------------ début et fin

(defun demarrer-essai (&key (sortie :coremidi) (noms '("Animots A" "Animots B")) cibles (avance 0)
                            (periode 60) chemin (lancer t))
  "Démarre un essai de Gerland.
SORTIE : :coremidi (sources virtuelles NOMS, ou destinations existantes CIBLES, par exemple
'(\"IAC Bus 1\" \"IAC Bus 2\")), ou :muette (rien ne sort, les messages sont comptés).
AVANCE : avance de l'horodatage CoreMIDI, en ms. PERIODE : secondes entre deux lignes du journal.
CHEMIN : journal, par défaut out/essai-AAAAMMJJ-HHMMSS.log. LANCER : appeler restart-function."
  (when *essai-minuterie*
    ;; un second start-dialog-callback lancerait une seconde chaîne de parties
    (error "Un essai est déjà en cours : (animots::arreter-essai) d'abord."))
  (setf *essai-debut* (get-universal-time)
        *essai-tas* '() *essai-retard-max* 0 *essai-tics* 0 *essai-tics-en-retard* 0
        *essai-messages* 0
        *essai-refus-initial* midishare::*refused-scores*
        *essai-chemin* (or chemin (merge-pathnames (format nil "essai-~A.log" (horodatage *essai-debut* nil))
                                                   (truename (ensure-directories-exist *session-directory*)))))
  (clrhash *essai-notes*)
  (setf *essai-journal* (open *essai-chemin* :direction :output :if-exists :append
                                             :if-does-not-exist :create :external-format :utf-8))
  ;; Gardé une seule fois : après un démarrage interrompu, midishare::*log* peut encore être le
  ;; flot de l'essai manqué (defvar garde la valeur quand ce fichier est rechargé).
  (unless *essai-log-initial* (setf *essai-log-initial* midishare::*log*))
  (setf midishare::*log* (make-broadcast-stream *essai-journal* *essai-log-initial*))
  (let ((demarre nil))
    (unwind-protect
         (progn (demarrer-essai-suite sortie noms cibles avance periode lancer)
                (setf demarre t))
      (unless demarre
        ;; démarrage interrompu (CoreMIDI, erreur de Gerland) : tout remettre en l'état
        (when *essai-minuterie* (mp:unschedule-timer *essai-minuterie*) (setf *essai-minuterie* nil))
        (setf midishare::*output* nil midishare::*log* *essai-log-initial* *essai-log-initial* nil)
        (ignore-errors (midishare::coremidi-close))
        (close *essai-journal*)
        (setf *essai-journal* nil))))
  *essai-chemin*)

(defun demarrer-essai-suite (sortie noms cibles avance periode lancer)
  "Fin de demarrer-essai : sortie MIDI, première ligne du journal, minuterie, restart-function."
  (let ((ports (ecase sortie
                 (:coremidi (setf *essai-pilote* nil)
                            (prog1 (midishare::coremidi-open :names noms :targets cibles :advance avance)
                              (setf *essai-pilote* #'midishare::coremidi-output)))
                 (:muette (setf *essai-pilote* nil) '("sortie muette")))))
    (setf midishare::*output* #'pilote-essai)
    (midishare::reset-lateness)
    (ecrire-journal "~A  essai de Gerland, ~A ; sortie : ~{~A~^, ~} ; avance ~D ms ; tas ~A ; journal de Gerland : ~A"
                    (horodatage) #+lispworks "LispWorks" #+sbcl "SBCL" #-(or lispworks sbcl) "Lisp"
                    ports avance (mo (heap-bytes)) (namestring (session-log-path))))
  (setf *essai-minuterie* (mp:make-timer 'rapport-essai-protege))
  (mp:schedule-timer-relative *essai-minuterie* periode periode)
  (when lancer (restart-function)))

(defun bilan-essai ()
  "Bilan de l'essai en cours ou achevé, sous forme de liste de propriétés."
  (let* ((mesures (reverse *essai-tas*))
         (octets (or (mapcar #'cdr mesures) (list (heap-bytes))))
         (tiers (max 1 (floor (length octets) 3))))
    (list :duree (- (get-universal-time) *essai-debut*)
          :parties *log-session-num*
          :tas-debut (first octets) :tas-fin (car (last octets))
          :tas-min (reduce #'min octets) :tas-max (reduce #'max octets)
          ;; minimum du premier et du dernier tiers : la tendance du tas vivant
          :tas-min-debut (reduce #'min (subseq octets 0 tiers))
          :tas-min-fin (reduce #'min (last octets tiers))
          :retard-max *essai-retard-max* :tics *essai-tics* :tics-en-retard *essai-tics-en-retard*
          :erreurs midishare::*errors* :refus (partitions-refusees)
          :messages *essai-messages* :notes-tenues (notes-tenues))))

(defun arreter-essai ()
  "Arrête Gerland (comme le bouton Stop), écrit le dernier rapport et le bilan, ferme le journal
et la sortie. Rend le bilan."
  (ignore-errors (stop-sequence))
  (when *essai-minuterie* (mp:unschedule-timer *essai-minuterie*) (setf *essai-minuterie* nil))
  (sleep 0.5)                           ; key-off de StopPlayer (ChaseOff)
  (rapport-essai-protege)
  (let ((b (bilan-essai)))
    (ecrire-journal "~A  bilan : ~A, ~D partie~:P ; tas de ~A à ~A (min ~A, max ~A ; minimum du premier tiers ~A, du dernier ~A) ; retard max ~D ms, ~D tics sur ~D à plus de 2 ms ; erreurs ~D ; partitions refusées ~D ; messages ~D ; notes tenues ~D"
                    (horodatage) (duree-hms (getf b :duree)) (getf b :parties)
                    (mo (getf b :tas-debut)) (mo (getf b :tas-fin)) (mo (getf b :tas-min)) (mo (getf b :tas-max))
                    (mo (getf b :tas-min-debut)) (mo (getf b :tas-min-fin))
                    (getf b :retard-max) (getf b :tics-en-retard) (getf b :tics)
                    (getf b :erreurs) (getf b :refus) (getf b :messages) (getf b :notes-tenues))
    (when (plusp (getf b :erreurs))
      (ecrire-journal ";; ATTENTION essai : ~D erreur(s) attrapée(s) par MidiShare émulé" (getf b :erreurs)))
    (when (plusp (getf b :refus))
      (ecrire-journal ";; ATTENTION essai : ~D partition(s) refusée(s) par le lecteur, autant de silences de la durée de la partie précédente" (getf b :refus)))
    (when (plusp (getf b :notes-tenues))
      (ecrire-journal ";; ATTENTION essai : ~D note(s) tenue(s) après l'arrêt" (getf b :notes-tenues)))
    (setf midishare::*output* nil
          midishare::*log* (or *essai-log-initial* midishare::*log*)
          *essai-log-initial* nil)
    (ignore-errors (midishare::coremidi-close))
    (when *essai-journal* (close *essai-journal*) (setf *essai-journal* nil))
    b))
