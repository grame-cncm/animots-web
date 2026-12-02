;;;; -*- coding: utf-8 -*-
;;;; Endurance accélérée de Gerland sous SBCL : des milliers de parties en horloge simulée.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-endurance.lisp [--graines N] [--parties P] [--depuis G]
;;;;                [--retard MS] [--marge MS] [--memoire K] [--dossier DOSSIER]
;;;;                [--panne arret|vide|notes]
;;;;
;;;; C'est la chaîne de la session réelle (lisp/sbcl-session.lisp, lisp/lance-gerland.lisp), sans
;;;; attendre : restart-function, start-sequence (calcul-partie dans ignore-errors, puis player1),
;;;; next-sequence et sa minuterie, le lecteur émulé, la minuterie de la fenêtre du lecteur
;;;; (update-pos, toutes les 0,5 s) et celle de print-sequence (toutes les secondes). Seul le temps
;;;; change : l'horloge de MidiShare est simulée (midishare::simulated-clock), et les minuteries
;;;; de MP sont remplacées par des minuteries qui suivent cette horloge. Le script saute d'une
;;;; échéance à la suivante : advance-to traite les événements de MidiShare jusqu'à l'échéance,
;;;; puis la minuterie est déclenchée. Des centaines d'heures d'installation se jouent ainsi en
;;;; quelques minutes. Rien ne sort : le pilote de MidiShare vérifie et compte les messages.
;;;;
;;;; Par défaut, 50 graines de 200 parties (10 000 parties, environ 450 heures, comme
;;;; `make endurance` pour le portage JavaScript). Pour chaque graine, *random-state* est semé, un
;;;; générateur de parties neuf est créé (g-parties), puis Gerland est lancé ; à la fin, il est
;;;; arrêté comme par le bouton Stop. Le tas est mesuré après un ramasse-miettes complet toutes les
;;;; K parties (250 par défaut). DOSSIER remplace out/endurance-lisp/ pour le journal de Gerland
;;;; (animots-session, vidé au début).
;;;;
;;;; Retard des minuteries (--retard, en ms, 0 par défaut). En temps réel, une minuterie expire
;;;; un peu après sa date. Ici, elle est déclenchée MS millisecondes après sa date, une fois
;;;; traités les tics de MidiShare jusque-là ; 0 est le cas le plus défavorable.
;;;;
;;;; Il compte à la fin de chaque partie. Le lecteur envoie l'événement typeScoreEnd à la date de
;;;; fin, et MidiShare le lui rend au tic suivant (msSorter.c) : le lecteur ne s'arrête qu'une
;;;; milliseconde après la fin de sa partition. Si la minuterie de next-sequence expire avant, la
;;;; partition suivante est refusée par SetAllTrackPlayer, StartPlayer relance la précédente, et
;;;; le typeScoreEnd en retard l'arrête aussitôt : la partie est un silence de la durée de la
;;;; précédente. C'est pourquoi msh-seq-all-duration (emul/restorations.lisp) ajoute une marge de
;;;; 50 ms à la fin de la partition (décision du 3 décembre 2026). --marge remplace cette marge :
;;;; avec --marge 0 et --retard 0, une partie sur deux est un silence, comme avant la décision.
;;;;
;;;; Problèmes cherchés (ligne « ATTENTION », code de sortie 1) :
;;;;  - arrêt : la chaîne des parties s'arrête (plus de minuterie de start-sequence) ;
;;;;  - boucle à vide : plus de 100 parties vides de suite (moins de 100 ms chacune), qui
;;;;    s'enchaîneraient en temps réel sans que rien ne soit joué ;
;;;;  - trou ou chevauchement : une partie ne commence pas à la fin de la précédente, ou le lecteur
;;;;    joue encore la précédente quand la suivante commence (sa partition est alors refusée) ;
;;;;  - erreur : une erreur dans le calcul d'une partie (attrapée par ignore-errors dans
;;;;    start-sequence), une erreur attrapée par MidiShare émulé, une erreur dans une minuterie ;
;;;;  - désordre : un message MIDI daté avant le précédent ;
;;;;  - notes tenues : des notes encore tenues au début d'une partie ou après l'arrêt ;
;;;;  - accumulation : la file de MidiShare, les applications ou les minuteries qui grandissent ;
;;;;  - mémoire : le tas vivant qui grandit (minimum du dernier tiers des mesures contre celui du
;;;;    premier tiers).
;;;;
;;;; --panne vérifie l'outil lui-même sur une chaîne fautive : « arret » supprime la minuterie de
;;;; la partie suivante à la 5e partie, « vide » rend msh-seq-all-duration nulle, « notes » retire
;;;; un key-off sur 50. Le script doit alors finir par le code 1.
;;;;
;;;; Ce que l'endurance ne vérifie pas : le temps réel (retards de l'horloge, ramasse-miettes
;;;; pendant le jeu), LispWorks, la sortie CoreMIDI. C'est l'objet des essais de l'étape 6.

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(defun option (nom defaut)
  (let ((reste (member nom (cdr sb-ext:*posix-argv*) :test #'string=)))
    (if reste (second reste) defaut)))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "charge-animots.lisp" *ici*)))
  (error (e)
    (format t "ÉCHEC du chargement :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(declaim (sb-ext:muffle-conditions style-warning warning))

;;; ------------------------------------------------------------------ minuteries simulées

;;; Les minuteries de MP (lisp/cales/sbcl.lisp) tournent en temps réel. Elles sont remplacées ici
;;; par des minuteries datées en millisecondes de l'horloge de MidiShare, que la boucle
;;; principale déclenche dans l'ordre de leurs échéances (à échéance égale, dans l'ordre où elles
;;; ont été programmées). Une minuterie créée avant ce remplacement (*player-timer*, au
;;; chargement de 2-Player-Window.lisp) reste une minuterie de sb-ext.

(in-package :mp)

(defstruct (minuterie-simulee (:conc-name minuterie-))
  fonction arguments (echeance 0) repetition (rang 0))

(defvar *minuteries* '() "Minuteries simulées programmées.")
(defvar *rang* 0 "Compteur des programmations, pour l'ordre à échéance égale.")

(defun make-timer (function &rest arguments)
  "Minuterie simulée qui appellera (apply FUNCTION ARGUMENTS)."
  (make-minuterie-simulee :fonction function :arguments arguments))

(defvar *retard* 0 "Retard de chaque minuterie sur sa date (ms), comme en temps réel.")

(defun schedule-timer-relative-milliseconds (timer ms &optional repetition-ms)
  "Programme TIMER à MS millisecondes de l'heure de MidiShare (plus *RETARD*), puis toutes les
REPETITION-MS."
  (setf (minuterie-echeance timer) (+ (midishare:MidiGetTime) (round ms) *retard*)
        (minuterie-repetition timer) (and repetition-ms (max 1 (round repetition-ms)))
        (minuterie-rang timer) (incf *rang*))
  (pushnew timer *minuteries*)
  timer)

(defun schedule-timer-relative (timer secondes &optional repetition)
  "Comme schedule-timer-relative-milliseconds, en secondes."
  (schedule-timer-relative-milliseconds timer (* secondes 1000) (and repetition (* repetition 1000))))

(defun unschedule-timer (timer)
  "Annule TIMER s'il est programmé."
  (if (minuterie-simulee-p timer)
      (setf *minuteries* (delete timer *minuteries*))
      (sb-ext:unschedule-timer timer)))

(defun prochaine-minuterie ()
  "La minuterie programmée dont l'échéance vient la première, ou NIL."
  (let ((m nil))
    (dolist (x *minuteries* m)
      (when (or (null m)
                (< (minuterie-echeance x) (minuterie-echeance m))
                (and (= (minuterie-echeance x) (minuterie-echeance m))
                     (< (minuterie-rang x) (minuterie-rang m))))
        (setf m x)))))

(defun declencher (m)
  "Avance l'horloge de MidiShare jusqu'à l'échéance de M, puis la déclenche."
  (midishare::advance-to (minuterie-echeance m))
  (if (minuterie-repetition m)
      (setf (minuterie-echeance m) (+ (minuterie-echeance m) (minuterie-repetition m))
            (minuterie-rang m) (incf *rang*))
      (setf *minuteries* (delete m *minuteries*)))
  (apply (minuterie-fonction m) (minuterie-arguments m)))

;;; ------------------------------------------------------------------ observation

(in-package :animots)

(defvar *problemes* '() "Problèmes trouvés, le plus récent d'abord.")
(defvar *problemes-comptes* (make-hash-table :test #'equal) "Problème (sans détail) → nombre.")

(defun probleme (sorte format &rest args)
  "Note un problème : SORTE (une chaîne) et son détail. Les 20 premiers de chaque sorte sont
gardés en entier ; les suivants sont seulement comptés."
  (when (<= (incf (gethash sorte *problemes-comptes* 0)) 20)
    (push (format nil "~A : ~?" sorte format args) *problemes*)))

(defvar *graine* 0 "Graine en cours.")
(defvar *parties* 0 "Parties commencées, toutes graines confondues.")
(defvar *parties-graine* 0 "Parties commencées dans la graine en cours.")
(defvar *ms-total* 0 "Durée d'installation jouée, en ms.")
(defvar *debut-precedente* nil "Date de début de la partie précédente (ms), ou NIL.")
(defvar *duree-precedente* 0 "msh-seq-all-duration de la partie précédente (ms).")
(defvar *vides* 0 "Parties vides (moins de 100 ms).")
(defvar *vides-de-suite* 0 "Parties vides de suite, jusqu'à la dernière.")
(defvar *vides-de-suite-max* 0 "Plus longue suite de parties vides.")
(defvar *duree-min* nil "Plus courte partie (ms).")
(defvar *duree-max* 0 "Plus longue partie (ms).")
(defvar *courtes* 0 "Parties de moins d'une seconde.")
(defvar *calcul-max* 0 "Plus long calcul et lancement d'une partie (ms de temps réel).")
(defvar *calcul-total* 0 "Temps réel passé dans start-sequence (ms).")
(defvar *erreurs-calcul* (make-hash-table :test #'equal) "Erreur de calcul-partie → nombre.")
(defvar *derniere-erreur* nil "Dernière erreur signalée pendant calcul-partie.")
(defvar *messages* 0 "Messages MIDI reçus par le pilote.")
(defvar *date-message* 0 "Date du dernier message MIDI (ms).")
(defvar *notes* (make-hash-table :test #'equal) "(port canal hauteur) → notes tenues.")
(defvar *notes-max* 0 "Plus grand nombre de notes tenues à la fois.")
(defvar *file-max* 0 "Plus grand nombre d'entrées en attente dans MidiShare au début d'une partie.")
(defvar *minuteries-max* 0 "Plus grand nombre de minuteries programmées.")
(defvar *tas* '() "Mesures du tas après ramasse-miettes : (parties . octets), la plus récente d'abord.")
(defvar *periode-memoire* 250 "Parties entre deux mesures du tas.")
(defvar *panne* nil "Panne simulée (--panne), pour vérifier l'outil.")

(defun notes-tenues () (loop for n being the hash-values of *notes* sum n))

(defun pilote (date port octets)
  "Pilote de MidiShare : vérifie l'ordre des dates, compte les messages, suit les notes."
  (incf *messages*)
  (when (< date *date-message*)
    (probleme "message en désordre" "graine ~D, ~D ms après ~D ms" *graine* date *date-message*))
  (setf *date-message* (max date *date-message*))
  (when (>= (length octets) 3)
    (let ((statut (logand (aref octets 0) #xF0))
          (cle (list port (logand (aref octets 0) #x0F) (aref octets 1))))
      (cond ((and (= statut #x90) (> (aref octets 2) 0))
             (incf (gethash cle *notes* 0))
             (setf *notes-max* (max *notes-max* (notes-tenues))))
            ((or (= statut #x80) (= statut #x90))
             (unless (and (eq *panne* :notes) (zerop (mod *messages* 50)))
               (when (> (gethash cle *notes* 0) 0) (decf (gethash cle *notes*)))))))))

(defun lecteur-joue-p ()
  "Vrai si le lecteur de la session joue encore."
  (and *session-mf-player*
       (progn (GetStatePlayer *session-mf-player* *restored-state*)
              (/= (s-state *restored-state*) kIdle))))

(defun mesurer-tas ()
  "Mesure le tas vivant, après un ramasse-miettes complet."
  (sb-ext:gc :full t)
  (push (cons *parties* (sb-kernel:dynamic-usage)) *tas*))

(defun avant-partie ()
  "Vérifications au début d'une partie, avant son calcul."
  (let ((date (midishare:MidiGetTime)))
    (when *debut-precedente*
      (let ((attendue (+ *debut-precedente* *duree-precedente* mp::*retard*)))
        (unless (= date attendue)
          (probleme "trou ou chevauchement" "graine ~D, partie ~D : commence à ~D ms au lieu de ~D ms"
                    *graine* *parties-graine* date attendue)))
      (when (lecteur-joue-p)
        (probleme "partie interrompue" "graine ~D, partie ~D : le lecteur joue encore la précédente"
                  *graine* *parties-graine*))
      (when (plusp (notes-tenues))
        (probleme "notes tenues entre deux parties" "graine ~D, partie ~D : ~D note(s)"
                  *graine* *parties-graine* (notes-tenues)))
      )
    (setf *file-max* (max *file-max* (fill-pointer midishare::*heap*))
          *minuteries-max* (max *minuteries-max* (length mp::*minuteries*))
          *debut-precedente* date)
    (incf *parties*)
    (incf *parties-graine*)))

(defun apres-partie (ms-reel)
  "Relevés à la fin de start-sequence : durée de la partie, temps de calcul."
  (let ((duree (msh-seq-all-duration)))
    (setf *duree-precedente* duree
          *duree-min* (if *duree-min* (min *duree-min* duree) duree)
          *duree-max* (max *duree-max* duree)
          *calcul-max* (max *calcul-max* ms-reel))
    (incf *calcul-total* ms-reel)
    (incf *ms-total* duree)
    (when (< duree 1000) (incf *courtes*))
    ;; Une partie sans note dure une vingtaine de ms : la fin de la partition vient 10 ticks
    ;; après son dernier événement.
    (if (< duree 100)
        (progn (incf *vides*)
               (setf *vides-de-suite-max* (max *vides-de-suite-max* (incf *vides-de-suite*))))
        (setf *vides-de-suite* 0))
    (when (zerop (mod *parties* *periode-memoire*)) (mesurer-tas))))


;;; start-sequence et calcul-partie de Gerland2013-4.lsp sont enveloppés, sans changer leur
;;; corps : les minuteries appellent start-sequence par son nom, et start-sequence appelle
;;; calcul-partie par son nom. L'erreur qui fait sortir calcul-partie (attrapée ensuite par
;;; ignore-errors dans start-sequence) est notée ; celles que le calcul attrape lui-même ne le
;;; sont pas.

(let ((start-sequence (fdefinition 'start-sequence))
      (calcul-partie (fdefinition 'calcul-partie)))
  (setf (fdefinition 'start-sequence)
        (lambda (gparties)
          (avant-partie)
          (let ((t0 (get-internal-real-time)))
            (funcall start-sequence gparties)
            (apres-partie (/ (* 1000.0 (- (get-internal-real-time) t0))
                             internal-time-units-per-second)))))
  (setf (fdefinition 'calcul-partie)
        (lambda (gparties)
          (let ((fini nil))
            (setf *derniere-erreur* nil)
            (unwind-protect
                 (handler-bind ((error (lambda (c) (setf *derniere-erreur* c))))
                   (multiple-value-prog1 (funcall calcul-partie gparties) (setf fini t)))
              (unless fini
                (let ((texte (if *derniere-erreur*
                                 (remove #\Newline (princ-to-string *derniere-erreur*))
                                 "sortie sans erreur")))
                  (incf (gethash texte *erreurs-calcul* 0))
                  (probleme "erreur dans le calcul d'une partie" "graine ~D, partie ~D : ~A"
                            *graine* *parties-graine* texte))))))))

;;; ------------------------------------------------------------------ pannes simulées

(defun installer-panne (panne)
  "Rend la chaîne fautive, pour vérifier que l'outil trouve le problème."
  (setf *panne* panne)
  (ecase panne
    (:arret (let ((next-sequence (fdefinition 'next-sequence)))
              (setf (fdefinition 'next-sequence)
                    (lambda (gparties dur)
                      (unless (= *parties-graine* 5) (funcall next-sequence gparties dur))))))
    (:vide (setf (fdefinition 'msh-seq-all-duration) (lambda () 0)))
    (:notes nil)))

;;; ------------------------------------------------------------------ boucle principale

(defparameter *vides-limite* 100
  "Parties vides de suite au-delà desquelles on conclut à une boucle à vide.")

(defun jouer-graine (graine parties)
  "Joue PARTIES parties de Gerland avec la graine GRAINE, puis l'arrête comme le bouton Stop."
  (setf *graine* graine *parties-graine* 0 *debut-precedente* nil *vides-de-suite* 0)
  (setf *random-state* (sb-ext:seed-random-state graine)
        *gparties* (g-parties))
  (if *dialog*
      (start-dialog-callback)
      (restart-function))               ; open-play-session, puis start-dialog-callback
  (loop while (< *parties-graine* parties)
        do (let ((m (mp::prochaine-minuterie)))
             (cond ((null m)
                    (probleme "arrêt" "graine ~D : plus aucune minuterie après ~D parties"
                              graine *parties-graine*)
                    (return))
                   ((not (find 'start-sequence mp::*minuteries* :key #'mp::minuterie-fonction))
                    (probleme "arrêt" "graine ~D : la partie suivante n'est plus programmée après ~D parties"
                              graine *parties-graine*)
                    (return))
                   ((> *vides-de-suite* *vides-limite*)
                    (probleme "boucle à vide" "graine ~D : ~D parties vides de suite, jusqu'à ~D ms"
                              graine *vides-de-suite* (midishare:MidiGetTime))
                    (return)))
             (handler-case (mp::declencher m)
               (error (e)
                 (probleme "erreur dans une minuterie" "graine ~D, ~A : ~A"
                           graine (mp::minuterie-fonction m) e))))
           (setf *minuteries-max* (max *minuteries-max* (length mp::*minuteries*))))
  ;; Fin de la graine : la partie en cours est arrêtée comme par le bouton Stop (StopPlayer
  ;; envoie les key-off des notes tenues), puis l'horloge avance d'une seconde.
  (stop-sequence)
  (midishare::advance 1000)
  (when (plusp (notes-tenues))
    (probleme "notes tenues après l'arrêt" "graine ~D : ~D note(s)" graine (notes-tenues))
    (clrhash *notes*))
  (setf mp::*minuteries* '()))

(defun mo (octets) (format nil "~,1F Mo" (/ octets 1048576)))

(defun rapport (graines debut-reel tas-depart sortie)
  "Écrit le bilan sur SORTIE ; rend vrai si aucun problème n'a été trouvé."
  (let* ((mesures (reverse *tas*))
         (octets (or (mapcar #'cdr mesures) (list tas-depart)))
         (tiers (max 1 (floor (length octets) 3)))
         (min-debut (reduce #'min (subseq octets 0 tiers)))
         (min-fin (reduce #'min (last octets tiers)))
         (heures (/ *ms-total* 3600000.0))
         (reel (/ (- (get-internal-real-time) debut-reel) internal-time-units-per-second 1.0)))
    (format sortie "~D parties, ~D graine~:P, ~,1F h d'installation simulée (~,1F jours)~%"
            *parties* graines heures (/ heures 24))
    (format sortie "parties : de ~D ms à ~,1F s, ~D de moins d'une seconde, ~D vides (moins de 100 ms), au plus ~D vides de suite~%"
            (or *duree-min* 0) (/ *duree-max* 1000.0) *courtes* *vides* *vides-de-suite-max*)
    (format sortie "calcul et lancement d'une partie : ~,1F ms en moyenne, ~,1F ms au plus~%"
            (if (plusp *parties*) (/ *calcul-total* *parties*) 0) *calcul-max*)
    (format sortie "partitions refusées par le lecteur (silence de la durée de la précédente) : ~D~%"
            midishare::*refused-scores*)
    (format sortie "messages MIDI : ~D ; notes tenues au plus : ~D ; file de MidiShare au plus : ~D entrées ; minuteries au plus : ~D~%"
            *messages* *notes-max* *file-max* *minuteries-max*)
    (format sortie "tas après ramasse-miettes : ~A au départ, puis de ~A à ~A (~D mesures ; minimum du premier tiers ~A, du dernier ~A)~%"
            (mo tas-depart) (mo (reduce #'min octets)) (mo (reduce #'max octets)) (length mesures)
            (mo min-debut) (mo min-fin))
    (loop for texte being the hash-keys of *erreurs-calcul* using (hash-value n)
          do (format sortie "erreur de calcul (~D) : ~A~%" n texte))
    (when (plusp midishare::*errors*)
      (probleme "erreur attrapée par MidiShare émulé" "~D" midishare::*errors*))
    (let ((applis (midishare:MidiCountAppls)))
      (format sortie "applications MidiShare ouvertes à la fin : ~D ; entrées en attente : ~D~%"
              applis (fill-pointer midishare::*heap*)))
    ;; Fuite : le tas vivant de la fin dépasse celui du début de plus de 10 % et de 2 Mo.
    (when (and (>= (length mesures) 6)
               (> (- min-fin min-debut) (max (* 2 1048576) (* 0.1 min-debut))))
      (probleme "mémoire" "le tas vivant passe de ~A à ~A" (mo min-debut) (mo min-fin)))
    (format sortie "calculé en ~,1F s (~D fois le temps réel)~%"
            reel (if (plusp reel) (round (/ *ms-total* 1000 reel)) 0))
    (if *problemes*
        (progn
          (dolist (p (reverse *problemes*))
            (format sortie ";; ATTENTION endurance : ~A~%" p))
          (loop for sorte being the hash-keys of *problemes-comptes* using (hash-value n)
                when (> n 20)
                  do (format sortie ";; ATTENTION endurance : ~A : ~D en tout~%" sorte n))
          nil)
        (progn (format sortie "aucun problème~%") t))))

(let* ((graines (parse-integer (cl-user::option "--graines" "50")))
       (parties (parse-integer (cl-user::option "--parties" "200")))
       (depuis (parse-integer (cl-user::option "--depuis" "1")))
       (dossier (cl-user::option "--dossier" nil))
       (panne (cl-user::option "--panne" nil))
       (sortie *standard-output*)
       (debut-reel (get-internal-real-time)))
  (setf *periode-memoire* (parse-integer (cl-user::option "--memoire" "250"))
        mp::*retard* (parse-integer (cl-user::option "--retard" "0")))
  (let ((marge (cl-user::option "--marge" nil)))
    (when marge (setf *end-margin* (parse-integer marge))))
  (setf *session-directory*
        (if dossier
            (pathname (if (char= (char dossier (1- (length dossier))) #\/)
                          dossier
                          (concatenate 'string dossier "/")))
            (merge-pathnames "endurance-lisp/" *session-directory*)))
  (let ((journal (merge-pathnames "animots-session" (ensure-directories-exist *session-directory*))))
    (when (probe-file journal) (delete-file journal)))
  (when panne (installer-panne (intern (string-upcase panne) :keyword)))
  (setf midishare::*output* #'pilote
        midishare::*log* *error-output*)
  (midishare::simulated-clock 0)
  (sb-ext:gc :full t)
  (let ((tas-depart (sb-kernel:dynamic-usage)))
    (format sortie "Endurance accélérée de Gerland sous SBCL : ~D graine~:P (depuis ~D) de ~D parties, minuteries en retard de ~D ms, marge de fin de partie de ~D ms~@[, panne simulée « ~A »~]~%"
            graines depuis parties mp::*retard* *end-margin* panne)
    (finish-output sortie)
    (dotimes (k graines)
      (let ((avant (length *problemes*)) (ms-avant *ms-total*))
        ;; Les sorties de Gerland (print 'start…) et son journal restent hors du terminal.
        (let ((*standard-output* (make-broadcast-stream)))
          (jouer-graine (+ depuis k) parties))
        (format sortie "graine ~D : ~D parties, ~,1F h~:[~; — problème~]~%"
                (+ depuis k) *parties-graine* (/ (- *ms-total* ms-avant) 3600000.0)
                (> (length *problemes*) avant))
        (finish-output sortie)))
    (let ((ok (rapport graines debut-reel tas-depart sortie)))
      (finish-output sortie)
      (sb-ext:exit :code (if ok 0 1) :abort t))))
