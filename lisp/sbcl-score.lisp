;;;; -*- coding: utf-8 -*-
;;;; Tests unitaires de l'émulation de CLCE.framework (lisp/emul/score.lisp), sous SBCL.
;;;;
;;;; Usage : sbcl --script lisp/sbcl-score.lisp
;;;; Chaque vérification imprime une ligne « ok » ou « ÉCHEC ». Code de sortie 0 si tout passe.
;;;; tests/lisp-chargement.test.js lance ce script (sauté sans SBCL).
;;;;
;;;; Ce sont les vérifications des fonctions S… du programme d'essai du C reconstruit
;;;; (lisp/reference/clce-framework/essai/essai.c), reprises une à une avec les mêmes valeurs
;;;; attendues : la traduction Lisp doit se comporter comme le C, anomalies comprises. Les
;;;; essais des pistes (Trk…) ne sont pas repris : ces fonctions ne sont pas traduites.
;;;;
;;;; Notation : une partition s'écrit « date/id … | … (pos=… date=…) », la barre marquant le
;;;; curseur ; l'id d'un événement est rangé dans son champ refnum, que CLCE ne lit jamais.

(defvar *ici* (make-pathname :name nil :type nil :version nil :defaults *load-truename*))

(handler-case
    (let ((*standard-output* (make-broadcast-stream)))
      (load (merge-pathnames "cales/sbcl.lisp" *ici*))
      (load (merge-pathnames "emul/paquets.lisp" *ici*) :external-format :utf-8)
      (load (merge-pathnames "emul/midishare.lisp" *ici*) :external-format :utf-8)
      ;; comme 2-MidiShare-Extension.lisp dans le chargement complet
      (use-package :midishare :animots)
      (load (merge-pathnames "emul/score.lisp" *ici*) :external-format :utf-8))
  (error (e)
    (format t "ÉCHEC du chargement de l'émulation :~%  ~A~%" e)
    (sb-ext:exit :code 1 :abort t)))

(in-package :animots)

(defvar *echecs* 0)

(defun verifie (quoi obtenu attendu)
  "Compare OBTENU à ATTENDU (equal) et imprime ok ou ÉCHEC."
  (let ((bon (equal obtenu attendu)))
    (format t "  ~:[ÉCHEC~;ok   ~] ~A~:[ (obtenu ~S, attendu ~S)~;~2*~]~%" bon quoi bon obtenu attendu)
    (unless bon (incf *echecs*))))

(defmacro essai (titre &body corps)
  "Un groupe de vérifications ; une erreur Lisp y compte pour un échec."
  `(progn
     (format t "~A~%" ,titre)
     (handler-case (progn ,@corps)
       (error (c) (incf *echecs*) (format t "  ÉCHEC erreur : ~A~%" c)))))

;;; ------------------------------------------------------------------ outils (comme essai.c)

(defun id (e) (midishare::ev-refnum e))

(defun ev (type id pitch vel &key (chan 0) (port 0))
  "Un événement de TYPE, d'identifiant ID (dans refnum)."
  (let ((e (MidiNewEv type)))
    (setf (midishare::ev-refnum e) id)
    (pitch e pitch) (vel e vel) (chan e chan) (port e port)
    e))

(defun ecrit (s date e)
  "Écriture « à la midi-send » : SGoEndDate puis SForwardWrite."
  (SGoEndDate s date)
  (SForwardWrite s e))

(defun avant (s)
  "Événements avant le curseur, du début au curseur."
  (reverse (loop for e = (score-rec-prev s) then (midishare::ev-link e) while e collect e)))

(defun apres (s)
  "Événements après le curseur, dans l'ordre."
  (loop for e = (score-rec-next s) then (midishare::ev-link e) while e collect e))

(defun texte (s)
  "Partition « date/id … | … (pos=… date=…) », sans bouger le curseur."
  (format nil "~{~A ~}|~{ ~A~} (pos=~D date=~D)"
          (mapcar (lambda (e) (format nil "~D/~D" (midishare::ev-date e) (id e))) (avant s))
          (mapcar (lambda (e) (format nil "~D/~D" (midishare::ev-date e) (id e))) (apres s))
          (score-rec-pos s) (score-rec-date s)))

(defun notes (s)
  "Liste « date/id/type[/dur] » d'une partition, du début à la fin."
  (format nil "~{~A~^ ~}"
          (mapcar (lambda (e)
                    (if (= (evtype e) typeNote)
                        (format nil "~D/~D/note~D" (midishare::ev-date e) (id e) (midishare::c-duration e))
                        (format nil "~D/~D/t~D" (midishare::ev-date e) (id e) (evtype e))))
                  (append (avant s) (apres s)))))

(defvar *journal* "" "Arguments reçus par sel-pair.")

(defun sel-pair (e)
  "Sélection : id pair (1 ou 0, comme un Boolean C). Le faux événement de tête, une cellule neuve
de refnum 255 (que les tests n'emploient pas), est noté « tête » et refusé."
  (if (= (id e) 255)
      (progn (setf *journal* (format nil "~Atête " *journal*)) 0)
      (progn (setf *journal* (format nil "~A~D " *journal* (id e)))
             (if (evenp (id e)) 1 0))))

(defun sel-id1 (e) (if (= (id e) 1) 1 0))
(defun trs-vel (e) (vel e 99))
(defun trs-plus-256 (e) (incf (midishare::ev-date e) 256))

(defun partition4 ()
  (let ((s (SNew)))
    (ecrit s 2 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 60 100))
    (ecrit s 10 (ev typeKeyOn 3 60 100))
    (ecrit s 5 (ev typeKeyOn 4 60 100))
    s))                                 ; 2/1 5/4 10/2 10/3

(defun partition-notes ()
  (let ((s (SNew)) e)
    (setf e (ev typeNote 1 60 100)) (dur e 100) (ecrit s 0 e)
    (ecrit s 50 (ev typeKeyOn 2 60 100))
    (setf e (ev typeNote 3 60 100)) (dur e 5) (ecrit s 80 e)
    (ecrit s 200 (ev typeKeyOn 4 60 100))
    (SGoBeginDate s 0)
    s))                                 ; 0/1(100) 50/2 80/3(5) 200/4

(defun partition-source ()
  (let ((src (SNew)))
    (ecrit src 0 (ev typeKeyOn 5 60 100))
    (ecrit src 0 (ev typeKeyOn 6 60 100))
    (ecrit src 10 (ev typeKeyOn 7 60 100))
    (ecrit src 50 (ev typeKeyOn 8 60 100))
    src))                               ; 0/5 0/6 10/7 50/8, curseur au bout

(defun partition-1234 (pas)
  "Quatre key-on d'id 1 à 4, aux dates 0, PAS, 2 PAS, 3 PAS."
  (let ((s (SNew)))
    (loop for i from 1 to 4 do (ecrit s (* pas (- i 1)) (ev typeKeyOn i 60 100)))
    s))

;;; ------------------------------------------------------------------ essais

(essai "partition vide"
  (let ((s (SNew)))
    (verifie "SPrevPos" (SPrevPos s) 0)
    (verifie "SNextPos" (SNextPos s) 1)
    (verifie "SCurDate" (SCurDate s) 0)
    (verifie "SPrevEv nul" (SPrevEv s) nil)
    (verifie "SNextEv nul" (SNextEv s) nil)
    (verifie "SSize" (SSize s nil 1000 1000) 0)
    (verifie "SSize(partition nulle)" (SSize nil nil 1000 1000) 0)
    (verifie "SGoBeforePos(…, 5) rend SNextPos" (SGoBeforePos s nil 5) 1)))

(essai "ordre d'insertion à date égale"
  (let ((s (partition4)))
    (verifie "SGoEndDate + SForwardWrite (midi-send)" (texte s) "2/1 5/4 | 10/2 10/3 (pos=2 date=5)")
    (SClearAll s)
    (verifie "SClearAll" (texte s) "| (pos=0 date=0)")
    (SGoBeginDate s 10) (SForwardWrite s (ev typeKeyOn 1 60 100))
    (SGoBeginDate s 10) (SForwardWrite s (ev typeKeyOn 2 60 100))
    (SGoBeginDate s 10)
    (verifie "SForwardWrite rend SNextPos" (SForwardWrite s (ev typeKeyOn 3 60 100)) 2)
    (verifie "SGoBeginDate + SForwardWrite (seq2score)" (texte s) "10/3 | 10/2 10/1 (pos=1 date=10)")
    (verifie "SBackwardWrite rend SNextPos" (SBackwardWrite s (ev typeKeyOn 4 60 100)) 2)
    (verifie "SBackwardWrite" (texte s) "10/3 | 10/4 10/2 10/1 (pos=1 date=10)")))

(essai "lecture et retrait"
  (let ((s (partition4)) e)
    (verifie "SGoBeginDate(0) rend 0" (SGoBeginDate s 0) 0)
    (verifie "au début" (texte s) "| 2/1 5/4 10/2 10/3 (pos=0 date=0)")
    (setf e (SForwardRead s)) (verifie "SForwardRead rend id" (id e) 1)
    (verifie "date = celle du nouveau suivant" (texte s) "2/1 | 5/4 10/2 10/3 (pos=1 date=5)")
    (setf e (SForwardRead s)) (verifie "SForwardRead rend id" (id e) 4)
    (setf e (SBackwardRead s)) (verifie "SBackwardRead rend id" (id e) 4)
    (verifie "date = celle du nouveau PRÉCÉDENT" (texte s) "2/1 | 5/4 10/2 10/3 (pos=1 date=2)")
    (SForwardRead s) (SForwardRead s) (SForwardRead s)
    (verifie "au bout, date inchangée" (texte s) "2/1 5/4 10/2 10/3 | (pos=4 date=10)")
    (verifie "SForwardRead au bout nul" (SForwardRead s) nil)
    (SGoBeginDate s 5)
    (setf e (SRemoveEv s))
    (verifie "SRemoveEv rend id" (id e) 4)
    (verifie "SRemoveEv : link non remis à nul" (eq (midishare::ev-link e) (SNextEv s)) t)
    (verifie "après SRemoveEv" (texte s) "2/1 | 10/2 10/3 (pos=1 date=10)")))

(essai "positions"
  (let ((s (partition4)))
    (verifie "SGoBeforePos(nul, 3)" (SGoBeforePos s nil 3) 3)
    (verifie "  état" (texte s) "2/1 5/4 | 10/2 10/3 (pos=2 date=10)")
    (verifie "SGoBeforePos(nul, 99)" (SGoBeforePos s nil 99) 5)
    (verifie "  état" (texte s) "2/1 5/4 10/2 10/3 | (pos=4 date=10)")
    (verifie "SGoBeforePos(nul, -5)" (SGoBeforePos s nil -5) 1)
    (verifie "  état" (texte s) "| 2/1 5/4 10/2 10/3 (pos=0 date=2)")
    (verifie "SGoBeforePos(nul, 2)" (SGoBeforePos s nil 2) 2)
    (verifie "  date du suivant" (texte s) "2/1 | 5/4 10/2 10/3 (pos=1 date=5)")
    (verifie "SGoAfterPos(1)" (SGoAfterPos s 1) 2)
    (verifie "  date du précédent" (texte s) "2/1 | 5/4 10/2 10/3 (pos=1 date=2)")
    (verifie "SGoAfterPos(0)" (SGoAfterPos s 0) 1)
    (verifie "  date du suivant faute de précédent" (texte s) "| 2/1 5/4 10/2 10/3 (pos=0 date=2)")
    ;; avec sélection (id pair : 4 et 2)
    (setf *journal* "")
    (verifie "SGoBeforePos(pair, 1)" (SGoBeforePos s #'sel-pair 1) 1)
    (verifie "  appels de sel" *journal* "1 ")
    (SGoAfterPos s 3)
    (verifie "SGoBeforePos(pair, 2) : avant le 1er sélectionné" (SGoBeforePos s #'sel-pair 2) 2)
    (verifie "  état" (texte s) "2/1 | 5/4 10/2 10/3 (pos=1 date=5)")
    (verifie "SGoBeforePos(pair, 3) : avant le 2e sélectionné" (SGoBeforePos s #'sel-pair 3) 3)
    (verifie "  état" (texte s) "2/1 5/4 | 10/2 10/3 (pos=2 date=10)")
    (verifie "SGoBeforePos(pair, 10)" (SGoBeforePos s #'sel-pair 10) 5)))

(essai "SMoveAtDate"
  (let ((s (SNew)))
    (loop for i from 1 to 4 do (ecrit s 10 (ev typeKeyOn i 60 100)))
    (SGoBeginDate s 10)
    (verifie "SMoveAtDate(nul, 2)" (SMoveAtDate s nil 2) 3)
    (SGoBeginDate s 10)
    (verifie "SMoveAtDate(pair, 5) : avant le 1er sélectionné" (SMoveAtDate s #'sel-pair 5) 2)
    (SGoBeginDate s 10)
    (verifie "SMoveAtDate(pair, 1)" (SMoveAtDate s #'sel-pair 1) 2)
    (SGoBeginDate s 10)
    (verifie "SMoveAtDate(nul, 0)" (SMoveAtDate s nil 0) 1)
    (SGoBeginDate s 5)
    (verifie "SMoveAtDate à une date sans événement" (SMoveAtDate s nil 9) 1)
    (verifie "  date inchangée" (SCurDate s) 5)))

(essai "SSize, SDuration"
  (let ((s (partition-notes)))
    (verifie "SSize(nul, 1000, 1000)" (SSize s nil 1000 1000) 4)
    (verifie "SSize(nul, 200, …) : borne stricte" (SSize s nil 200 1000) 3)
    (verifie "SSize(nul, 1000, 2)" (SSize s nil 1000 2) 2)
    (verifie "SSize(pair, 1000, 1)" (SSize s #'sel-pair 1000 1) 1)
    (verifie "SSize(nul, 0, 5)" (SSize s nil 0 5) 0)
    (verifie "SDuration(nul, 1000, 1000, 0)" (SDuration s nil 1000 1000 0) 200)
    (verifie "SDuration(nul, 200, 1000, 0)" (SDuration s nil 200 1000 0) 80)
    (verifie "SDuration(nul, 200, 1000, 1)" (SDuration s nil 200 1000 1) 100)
    (SGoBeginDate s 50)
    (verifie "SDuration(nul, 1000, 1000, 1) depuis 50" (SDuration s nil 1000 1000 1) 150)
    (verifie "  le curseur n'a pas bougé" (SNextPos s) 2)))

(essai "SCopy, SCut, SSplice"
  (let ((s (partition-notes)) (d (SNew)))
    (SGoBeginDate s 50)
    (verifie "SCopy(nul, 100, 1000)" (SCopy s d nil 100 1000) 2)
    (verifie "  destination" (texte d) "| 0/2 30/3 (pos=0 date=0)")
    (verifie "  source inchangée" (texte s) "0/1 | 50/2 80/3 200/4 (pos=1 date=50)")

    (setf s (partition-1234 10))
    (SGoBeginDate s 0)
    (setf *journal* "")
    (verifie "SCut(pair, 1000, 1000)" (SCut s d #'sel-pair 1000 1000) 2)
    (verifie "  sel reçoit le PRÉCÉDENT" *journal* "tête 1 2 2 ")
    (verifie "  source" (texte s) "| 0/1 10/2 (pos=0 date=0)")
    (verifie "  destination" (texte d) "| 20/3 30/4 (pos=0 date=0)")

    (setf s (partition-1234 10))
    (SGoBeginDate s 10)
    (verifie "SSplice(15, grand)" (SSplice s d 15 1000000) 2)
    (verifie "  source refermée de 15" (texte s) "0/1 | 15/4 (pos=1 date=10)")
    (verifie "  destination" (texte d) "| 0/2 10/3 (pos=0 date=0)")

    (setf s (partition-1234 10))
    (SGoBeginDate s 10)
    (verifie "SSplice(300000000, 1)" (SSplice s d 300000000 1) 1)
    (verifie "  premier restant ramené à la date courante" (texte s) "0/1 | 10/3 20/4 (pos=1 date=10)")))

(essai "SMix, SInsert"
  (let ((s (SNew)) (src (partition-source)))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 60 100))
    (ecrit s 20 (ev typeKeyOn 3 60 100))
    (SGoBeginDate s 10)
    (verifie "SMix(nul, nul, 20, 100)" (SMix s src nil nil 20 100) 3)
    (verifie "  après les événements de même date" (texte s)
             "0/1 | 10/2 10/5 10/6 20/3 20/7 (pos=1 date=10)")
    (verifie "  source ramenée au début" (texte src) "| 0/5 0/6 10/7 50/8 (pos=0 date=0)")

    (setf s (SNew))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 60 100))
    (ecrit s 20 (ev typeKeyOn 3 60 100))
    (SGoBeginDate s 10)
    (verifie "SInsert(nul, nul, 20, 100)" (SInsert s src nil nil 20 100) 3)
    (verifie "  la suite reculée de 20" (texte s) "0/1 | 10/5 10/6 20/7 30/2 40/3 (pos=1 date=10)")
    (verifie "SInsert(source nulle) : décale quand même" (SInsert s nil nil nil 5 100) 0)
    (verifie "  état" (texte s) "0/1 | 15/5 15/6 25/7 35/2 45/3 (pos=1 date=10)")))

(essai "STransform, SSort"
  (let ((s (SNew)))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 60 100))
    (ecrit s 20 (ev typeKeyOn 3 60 100))
    (SGoBeginDate s 0)
    (verifie "STransform(trs, nul, …) : trs en 2e argument" (STransform s #'trs-vel nil 1000 1000) 3)
    (verifie "  vélocité changée" (vel (SNextEv s)) 99)
    (verifie "STransform(trs nul) rend 0" (STransform s nil #'sel-id1 1000 1000) 0)
    (verifie "STransform(+256 sur id 1)" (STransform s #'trs-plus-256 #'sel-id1 1000 1000) 1)
    (verifie "  SSort i386 : 256 passe avant 10 et 20" (texte s) "| 256/1 10/2 20/3 (pos=0 date=0)")

    (setf s (SNew))
    (ecrit s 1 (ev typeKeyOn 1 60 100))
    (ecrit s 2 (ev typeKeyOn 2 60 100))
    (ecrit s 256 (ev typeKeyOn 3 60 100))
    (ecrit s 513 (ev typeKeyOn 4 60 100))
    (SSort s)
    (verifie "SSort de 1, 2, 256, 513 (clé = date aux octets inversés)" (texte s)
             "256/3 1/1 | 513/4 2/2 (pos=2 date=513)")
    (let ((*i386-sort* nil))
      (SSort s)
      (verifie "SSort de la tranche ppc (*i386-sort* faux) : tri correct" (texte s)
               "1/1 2/2 256/3 | 513/4 (pos=3 date=513)"))

    (setf s (SNew))
    (loop for i from 1 to 4 do (ecrit s 7 (ev typeKeyOn i 60 100)))
    (SGoBeginDate s 7)
    (SForwardRead s) (SForwardRead s)
    (SSort s)
    (verifie "SSort à dates égales : après le curseur, puis avant à l'envers" (texte s)
             "| 7/3 7/4 7/2 7/1 (pos=0 date=7)")))

(essai "SMatchKeyOff"
  (let ((s (SNew)))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 62 100))
    (ecrit s 100 (ev typeKeyOff 3 60 0))
    (ecrit s 150 (ev typeKeyOn 4 62 0))      ; KeyOn vélocité 0
    (ecrit s 200 (ev typeKeyOff 5 64 0))     ; sans KeyOn
    (ecrit s 300 (ev typeKeyOn 6 60 100))    ; jamais fermé
    (SGoBeginDate s 150)
    (verifie "SMatchKeyOff rend le nombre de notes" (SMatchKeyOff s) 2)
    (verifie "  événements" (notes s) "0/1/note100 10/2/note140 200/5/t2 300/6/t1")
    (verifie "  curseur au bout, date 0" (texte s) "0/1 10/2 200/5 300/6 | (pos=4 date=0)")

    (setf s (SNew))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 70000 (ev typeKeyOff 2 60 0))
    (SMatchKeyOff s)
    (verifie "durée tronquée sur 16 bits (70000 - 65536)" (notes s) "0/1/note4464")

    (setf s (SNew))
    (ecrit s 0 (ev typeKeyOn 1 60 100))
    (ecrit s 10 (ev typeKeyOn 2 60 100))
    (ecrit s 20 (ev typeKeyOff 3 60 0))
    (ecrit s 30 (ev typeKeyOn 4 60 100))
    (ecrit s 40 (ev typeKeyOff 5 60 0))
    (ecrit s 50 (ev typeKeyOff 6 60 0))
    (SMatchKeyOff s)
    (verifie "appariement non FIFO (case libérée reprise)" (notes s) "0/1/note20 10/2/note40 30/4/note10")

    (setf s (SNew))
    (ecrit s 0 (ev typeKeyOn 1 60 100 :chan 1))
    (ecrit s 10 (ev typeKeyOff 2 60 0 :chan 2))
    (ecrit s 20 (ev typeKeyOn 3 61 100 :port 1))
    (ecrit s 30 (ev typeKeyOff 4 61 0 :port 0))
    (verifie "canal ou port différents : pas de note" (SMatchKeyOff s) 0)))

;;; ------------------------------------------------------------------ propres à la traduction

(essai "entiers venus de Lisp (interface CFFI de 2011)"
  (let ((s (partition4)))
    (SGoBeginDate s 0)
    (verifie "most-positive-fixnum vaut 2^29 - 1, celui de LispWorks 32 bits"
             (SSize s nil most-positive-fixnum most-positive-fixnum) 4)
    (verifie "une date négative vaut 0" (SGoBeginDate s -7) 0)
    (verifie "une sélection qui ne rend pas d'entier (erreur rattrapée) compte pour 0"
             (SSize s (lambda (e) (declare (ignore e)) (values)) 1000 1000) 0)
    (verifie "seul l'octet bas du résultat compte (256 vaut 0)"
             (SSize s (lambda (e) (declare (ignore e)) 256) 1000 1000) 0)))

(essai "SSplice qui plantait en 2011"
  (let ((s (partition-1234 10)) (d (SNew)))
    (SGoBeginDate s 10)
    (verifie "dur > 200 000 000 sans rien après le curseur : erreur Lisp"
             (handler-case (progn (SSplice s d 300000000 100) :sans-erreur)
               (error () :erreur))
             :erreur)))

(format t "~D échec~:P.~%" *echecs*)
(sb-ext:exit :code (if (zerop *echecs*) 0 1))
