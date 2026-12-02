;;;; -*- coding: utf-8 -*-
;;;; Lance Gerland dans LispWorks, à la place de l'image enregistrée de 2013.
;;;;
;;;; En 2013, l'image de LispWorks appelait restart-function à son démarrage. L'édition Personal
;;;; n'enregistre pas d'image : on charge ce fichier depuis l'IDE (File > Load…). Il charge
;;;; Animots (charge-animots.lisp) s'il ne l'est pas déjà, puis lisp/essai-session.lisp, ouvre la
;;;; sortie CoreMIDI et appelle restart-function : la fenêtre de commande de Gerland s'ouvre et
;;;; les parties s'enchaînent.
;;;;
;;;; Réglages : les quatre paramètres ci-dessous, à modifier avant de charger.
;;;;
;;;; Pendant la session, une ligne est écrite au journal d'essai (out/essai-….log) toutes les
;;;; *gerland-periode* secondes : parties jouées, tas, retard de l'horloge, erreurs, messages,
;;;; notes tenues. Pour finir et écrire le bilan, évaluer dans le Listener :
;;;;
;;;;     (animots::arreter-essai)
;;;;
;;;; Le bouton « Arrèter » de Gerland arrête la musique, sans bilan ni fermeture du journal.
;;;; L'édition Personal s'arrête d'elle-même au bout de 5 heures : appeler arreter-essai avant.
;;;; Le journal de Gerland lui-même (une entrée par partie) est out/animots-session.

(in-package :cl-user)

(defparameter *gerland-cibles* '()
  "Destinations CoreMIDI existantes des ports 0 et 1 de MidiShare (une partie de leur nom), par
exemple '(\"IAC Bus 1\" \"IAC Bus 2\"). Vide : le pilote crée deux sources virtuelles, « Animots A »
(port 0) et « Animots B » (port 1), que Kontakt peut écouter directement.")

(defparameter *gerland-avance* 0
  "Avance de l'horodatage CoreMIDI, en ms : 0 comme en 2013 ; 30 absorbe les retards du
ramasse-miettes (README, « Le pilote CoreMIDI »), au prix d'un décalage constant.")

(defparameter *gerland-periode* 60 "Secondes entre deux lignes du journal d'essai.")

(defparameter *gerland-sortie* :coremidi
  ":coremidi, ou :muette pour un essai sans aucune sortie MIDI (les messages sont comptés).")

(let ((ici (make-pathname :name nil :type nil :version nil :defaults *load-truename*)))
  ;; Animots est chargé si tous les fichiers de *ordre* le sont : un chargement interrompu par
  ;; une erreur laisse le paquet du chargeur, mais une liste incomplète.
  (unless (let ((p (find-package :animots-chargeur)))
            (and p (= (length (symbol-value (find-symbol "*FICHIERS-CHARGES*" p)))
                      (length (symbol-value (find-symbol "*ORDRE*" p))))))
    (load (merge-pathnames "charge-animots.lisp" ici)))
  (load (merge-pathnames "essai-session.lisp" ici) :external-format :utf-8))

(format t "~&;; Journal d'essai : ~A~%"
        (animots::demarrer-essai :sortie *gerland-sortie* :cibles *gerland-cibles*
                                 :avance *gerland-avance* :periode *gerland-periode*))
