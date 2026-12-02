;;;; -*- coding: utf-8 -*-
;;;; Émulation de CLCE.framework (fonctions S…) : remplace 2-CLCE/4-Midi-Score-Interface.lisp.
;;;;
;;;; Traduction en Lisp, fonction par fonction, du C reconstruit d'après le binaire i386 du
;;;; 17 octobre 2011 (lisp/reference/clce-framework/Score.c, dont le README décrit chaque
;;;; fonction). Rien n'est corrigé : les anomalies du binaire, marquées SIC dans le C, le sont
;;;; aussi ici. Les fonctions de piste (Trk…) ne sont pas traduites : aucun fichier chargé ne
;;;; les appelle.
;;;;
;;;; Une partition est un curseur en « fermeture éclair » : PREV commence la liste, chaînée à
;;;; rebours par link, des événements avant le curseur ; NEXT la liste dans l'ordre des
;;;; événements après lui ; POS compte les événements avant le curseur ; DATE est la date
;;;; courante, que les pas élémentaires ne mettent pas à jour.
;;;;
;;;; Entiers. Les arguments long viennent de Lisp comme en 2011 par l'interface CFFI : tronqués
;;;; à 32 bits signés, sauf most-positive-fixnum, que 5-Midi-Score.lisp passe pour « sans
;;;; limite » : il vaut ici sa valeur de LispWorks 32 bits en 2011, 536 870 911. Les dates sont
;;;; des entiers de 32 bits sans signe, et leurs sommes sont faites modulo 2^32.
;;;;
;;;; Pointeurs. La partition nulle est NIL ; les fonctions que le binaire faisait planter sur
;;;; elle signalent ici une erreur Lisp. Le C traite parfois l'adresse d'un champ pointeur
;;;; comme un faux événement dont seul link compte (&s->next) : on emploie une cellule neuve
;;;; (date 0, type 0, refnum 255), dont le link est recopié à la fin. C'est ce faux événement
;;;; que reçoit la sélection au premier tour de SCut (passage incertain du README : ses champs
;;;; étaient indéterminés en 2011).
;;;;
;;;; Rappels. Une sélection est une fonction de (événement) qui rend un entier, dont seul
;;;; l'octet bas compte (le binaire teste %al), ou NIL pour « tous les événements ». Une
;;;; sélection qui ne rend pas d'entier (c-select-int rend (values) après une erreur) compte
;;;; pour 0 : le binaire lisait alors un octet indéterminé. Une transformation est une fonction
;;;; de (événement), ou NIL.
;;;;
;;;; Tri (SSort). Le binaire trie sur la date aux octets inversés quand il tourne sur i386
;;;; (Mac Intel), correctement sur ppc. *tri-i386* choisit ; par défaut i386, la machine de
;;;; Gerland en 2013 étant vraisemblablement un Mac Intel (passage incertain du README).

(in-package :animots)

;;; ------------------------------------------------------------------ outils

(defconstant +fixnum-2011+ 536870911
  "most-positive-fixnum de LispWorks 32 bits en 2011 (2^29 - 1).")

(defun long-c (x)
  "X passé à un paramètre long du framework par l'interface CFFI de 2011."
  (if (>= x most-positive-fixnum)
      +fixnum-2011+
      (midishare::s32 (ldb (byte 32 0) x))))

(defun u32 (x)
  "X modulo 2^32 (unsigned long de i386)."
  (ldb (byte 32 0) x))

(defmacro lien (e) "Le link de l'événement E." `(midishare::ev-link ,e))
(defmacro date-ev (e) "La date de l'événement E." `(midishare::ev-date ,e))

(defun faux-evenement (lien)
  "Événement factice qui tient lieu de l'adresse d'un champ pointeur, de link LIEN."
  (let ((e (midishare::%nouvel-ev 0)))
    (setf (midishare::ev-link e) lien)
    e))

(defun selectionne (sel e)
  "Résultat de la sélection SEL pour E : octet bas de l'entier rendu (0 à 255)."
  (let ((r (funcall sel e)))
    (if (integerp r) (logand r #xff) 0)))

(defun retenu-p (sel e)
  "Vrai si E est retenu : pas de sélection, ou sélection non nulle."
  (or (null sel) (/= 0 (selectionne sel e))))

(defvar *tri-i386* t
  "Vrai : SSort trie comme la tranche i386 du binaire (date aux octets inversés). Faux : comme
la tranche ppc (tri correct).")

;;; ------------------------------------------------------------------ partition

(defstruct (partition (:constructor %nouvelle-partition ()) (:copier nil))
  "Partition de CLCE.framework (ScoreRec)."
  (pos 0)
  (date 0)
  (prev nil)
  (next nil))

(defmethod print-object ((s partition) flux)
  (print-unreadable-object (s flux)
    (format flux "partition pos ~D date ~D" (partition-pos s) (partition-date s))))

(defun pas-avant (s)
  "Fait passer next avant le curseur (StepForward). Ne touche pas à la date courante."
  (let ((e (partition-next s)))
    (setf (partition-next s) (lien e)
          (lien e) (partition-prev s)
          (partition-prev s) e)
    (incf (partition-pos s))))

(defun pas-arriere (s)
  "Fait passer prev après le curseur (StepBackward). Ne touche pas à la date courante."
  (let ((e (partition-prev s)))
    (setf (partition-prev s) (lien e)
          (lien e) (partition-next s)
          (partition-next s) e)
    (decf (partition-pos s))))

;;; ------------------------------------------------------------------ création et destruction

(defun SNew ()
  "0x30b4 : partition vide, curseur au début, date 0."
  (%nouvelle-partition))

(defun SClearAll (s)
  "0x2e84 : libère tous les événements, remet la partition à vide."
  (setf (partition-prev s) nil
        (partition-next s) nil
        (partition-pos s) 0
        (partition-date s) 0)
  (values))

(defun SFree (s)
  "0x3095 : SClearAll, puis libération de la partition."
  (SClearAll s))

;;; ------------------------------------------------------------------ information

(defun SCurDate (s) "0x2a51 : date courante." (midishare::s32 (partition-date s)))
(defun SPrevPos (s) "0x2a5c : nombre d'événements avant le curseur." (partition-pos s))
(defun SNextPos (s) "0x2a66 : position de l'événement suivant." (1+ (partition-pos s)))
(defun SPrevEv (s) "0x2a71 : événement précédent." (partition-prev s))
(defun SNextEv (s) "0x2a7c : événement suivant." (partition-next s))

(defun SSize (s sel dur len)
  "0x2a87 : nombre d'événements sélectionnés après le curseur, de date < date courante + dur,
au plus len. Ne bouge rien."
  (let ((dur (long-c dur)) (len (long-c len)) (n 0))
    (if (or (null s) (<= dur 0) (<= len 0))
        0
        (let ((fin (u32 (+ dur (partition-date s)))))
          (loop for e = (partition-next s) then (lien e)
                while (and e (< (date-ev e) fin) (< n len))
                do (when (retenu-p sel e) (incf n)))
          n))))

(defun SDuration (s sel dur len full)
  "0x2ae1 : durée du segment depuis la date courante. Sans FULL (0), écart du DERNIER événement
sélectionné ; avec FULL, maximum des fins (date, plus la durée lue sans signe sur 16 bits pour
une note)."
  (let ((dur (long-c dur)) (len (long-c len)) (full (long-c full)) (n 0) (d 0))
    (if (or (null s) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (partition-date s))
               (fin (u32 (+ dur d0))))
          (loop for e = (partition-next s) then (lien e)
                while (and e (< (date-ev e) fin) (< n len))
                do (when (retenu-p sel e)
                     (incf n)
                     (let ((tt (date-ev e)))
                       (if (/= full 0)
                           (progn
                             (when (= (midishare::ev-type e) typeNote)
                               (setf tt (u32 (+ tt (ldb (byte 16 0) (midishare::info-16 e 1))))))
                             (let ((ecart (midishare::s32 (u32 (- tt d0)))))
                               (when (< d ecart) (setf d ecart))))
                           (setf d (midishare::s32 (u32 (- tt d0))))))))
          d))))

;;; ------------------------------------------------------------------ déplacements

(defun SGoBeginDate (s date)
  "0x2c30 : curseur avant le premier événement de date >= date (bornée à 0) ; date courante =
date. Recule OU avance, jamais les deux. Rend la date."
  (let* ((date (long-c date))
         (d (if (< date 0) 0 date))
         (e (partition-prev s)))
    (if (and e (>= (date-ev e) d))
        (loop do (pas-arriere s)
              while (and (partition-prev s) (>= (date-ev (partition-prev s)) d)))
        (loop while (and (partition-next s) (< (date-ev (partition-next s)) d))
              do (pas-avant s)))
    (setf (partition-date s) d)
    d))

(defun SGoEndDate (s date)
  "0x2ce4 : curseur après le dernier événement de date <= date (bornée à 0) ; date courante =
date. Rend la date."
  (let* ((date (long-c date))
         (d (if (< date 0) 0 date))
         (e (partition-next s)))
    (if (and e (<= (date-ev e) d))
        (loop do (pas-avant s)
              while (and (partition-next s) (<= (date-ev (partition-next s)) d)))
        (loop while (and (partition-prev s) (> (date-ev (partition-prev s)) d))
              do (pas-arriere s)))
    (setf (partition-date s) d)
    d))

(defun date-apres-position (s suivant-d-abord)
  "Date courante après un déplacement par position : celle du suivant, à défaut du précédent
(ou l'inverse si SUIVANT-D-ABORD est faux), à défaut 0."
  (let ((a (if suivant-d-abord (partition-next s) (partition-prev s)))
        (b (if suivant-d-abord (partition-prev s) (partition-next s))))
    (setf (partition-date s) (cond (a (date-ev a)) (b (date-ev b)) (t 0)))))

(defun SGoBeforePos (s sel pos)
  "0x2d41 : sans sélection, curseur tel que SNextPos = pos (borné). Avec sélection : retour au
début, puis avance avant le (pos-1)-ième événement sélectionné (sel est appelée au moins une
fois s'il y a un événement). Date courante : suivant, sinon précédent, sinon 0. Rend SNextPos."
  (let ((pos (long-c pos)))
    (if sel
        (let ((n (- pos 1)))
          (loop while (partition-prev s) do (pas-arriere s))
          (loop for e = (partition-next s)
                while e
                do (decf n (selectionne sel e))
                   (when (<= n 0) (return))
                   (pas-avant s)))
        (let ((n (- (- pos 1) (partition-pos s))))
          (if (>= n 0)
              (loop while (partition-next s)
                    do (when (= (decf n) -1) (return))
                       (pas-avant s))
              (loop while (partition-prev s)
                    do (when (= (incf n) 1) (return))
                       (pas-arriere s)))))
    (date-apres-position s t)
    (1+ (partition-pos s))))

(defun SGoAfterPos (s pos)
  "0x2e0e : curseur tel que SPrevPos = pos (borné). Date courante : précédent, sinon suivant,
sinon 0. Rend SNextPos."
  (let ((n (- (long-c pos) (partition-pos s))))
    (if (>= n 0)
        (loop while (partition-next s)
              do (when (= (decf n) -1) (return))
                 (pas-avant s))
        (loop while (partition-prev s)
              do (when (= (incf n) 1) (return))
                 (pas-arriere s)))
    (date-apres-position s nil)
    (1+ (partition-pos s))))

(defun SMoveAtDate (s sel len)
  "0x2c8d : avance sur les événements de date égale à la date courante qui ne sont pas
sélectionnés (tous si sel est nul), en en examinant au plus len. Rend SNextPos."
  (let ((d (partition-date s)) (len (long-c len)))
    (loop for e = (partition-next s)
          while (and e (= (date-ev e) d) (/= (decf len) -1)
                     (or (null sel) (= 0 (selectionne sel e))))
          do (pas-avant s))
    (1+ (partition-pos s))))

;;; ------------------------------------------------------------------ lecture, écriture

(defun SForwardRead (s)
  "0x2ba4 : rend l'événement suivant et passe le curseur après lui ; date courante = celle du
nouvel événement suivant, s'il existe."
  (let ((e (partition-next s)))
    (when e
      (pas-avant s)
      (when (partition-next s) (setf (partition-date s) (date-ev (partition-next s)))))
    e))

(defun SBackwardRead (s)
  "0x2b77 : rend l'événement précédent et passe le curseur avant lui. SIC : date courante =
celle du NOUVEL événement PRÉCÉDENT, s'il existe."
  (let ((e (partition-prev s)))
    (when e
      (pas-arriere s)
      (when (partition-prev s) (setf (partition-date s) (date-ev (partition-prev s)))))
    e))

(defun SForwardWrite (s e)
  "0x2bd1 : insère E avant le curseur, à la date courante (sa date est écrasée). Rend SNextPos."
  (setf (date-ev e) (partition-date s)
        (lien e) (partition-prev s)
        (partition-prev s) e)
  (1+ (incf (partition-pos s))))

(defun SBackwardWrite (s e)
  "0x2bf4 : insère E après le curseur, à la date courante. Rend SNextPos."
  (setf (date-ev e) (partition-date s)
        (lien e) (partition-next s)
        (partition-next s) e)
  (1+ (partition-pos s)))

(defun SRemoveEv (s)
  "0x2c10 : retire l'événement suivant et le rend. SIC : son link n'est pas remis à NIL. Date
courante = celle du nouvel événement suivant, s'il existe."
  (let ((e (partition-next s)))
    (when e
      (setf (partition-next s) (lien e))
      (when (partition-next s) (setf (partition-date s) (date-ev (partition-next s)))))
    e))

;;; ------------------------------------------------------------------ couper, copier, coller

(defun SCopy (s dst sel dur len)
  "0x3001 : vide DST, puis y copie les événements sélectionnés du segment de S, dates ramenées
à la date courante de S. Rend le nombre de copies. SIC : DST est vidé avant la lecture de S."
  (let ((dur (long-c dur)) (len (long-c len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((n 0)
               (tete (progn (SClearAll dst) (faux-evenement nil)))
               (queue tete)
               (d0 (partition-date s))
               (fin (u32 (+ dur d0))))
          (loop for e = (partition-next s) then (lien e)
                while (and e (< (date-ev e) fin) (< n len))
                do (when (retenu-p sel e)
                     (let ((c (MidiCopyEv e)))
                       (when c
                         (incf n)
                         (setf (date-ev c) (u32 (- (date-ev c) d0))
                               (lien queue) c
                               queue c)))))
          (setf (lien queue) nil
                (partition-next dst) (lien tete))
          n))))

(defun SCut (s dst sel dur len)
  "0x2edb : comme SCopy, mais déplace les événements. SIC : la sélection reçoit l'événement qui
PRÉCÈDE le candidat parmi ceux qui restent dans S (au premier tour, un faux événement). Rend le
nombre d'événements coupés."
  (let ((dur (long-c dur)) (len (long-c len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (partition-date s))
               (fin (u32 (+ dur d0)))
               (tete-s (faux-evenement (partition-next s)))
               (prec tete-s)
               (e (partition-next s))
               (tete-d (progn (SClearAll dst) (faux-evenement nil)))
               (queue tete-d)
               (n 0))
          (loop while (and e (< (date-ev e) fin) (< n len))
                do (if (or (null sel) (/= 0 (selectionne sel prec)))
                       (let ((suivant (lien e)))
                         (setf (lien prec) suivant)
                         (incf n)
                         (setf (date-ev e) (u32 (- (date-ev e) d0))
                               (lien queue) e
                               queue e
                               e suivant))
                       (setf prec e
                             e (lien e))))
          (setf (lien queue) nil
                (partition-next s) (lien tete-s)
                (partition-next dst) (lien tete-d))
          n))))

(defun SSplice (s dst dur len)
  "0x2f85 : SCut sans sélection, puis recule de dur la date des événements restants après le
curseur. Si dur > 200 000 000, le décalage devient date(next) - date courante ; SIC : le
binaire plantait s'il ne restait rien après le curseur."
  (let ((dur (long-c dur)) (len (long-c len)))
    (if (or (null s) (null dst) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (partition-date s))
               (n (SCut s dst nil dur len)))
          (when (> dur 200000000)
            (unless (partition-next s)
              (error "SSplice : le binaire de 2011 plantait ici (plus rien après le curseur)."))
            (setf dur (midishare::s32 (u32 (- (date-ev (partition-next s)) d0)))))
          (loop for e = (partition-next s) then (lien e)
                while e
                do (setf (date-ev e) (u32 (- (date-ev e) dur))))
          n))))

;;; ------------------------------------------------------------------ mélanger, insérer

(defun SMix (s src sel trs dur len)
  "0x351f : mélange dans S, à partir de sa date courante, les copies des événements sélectionnés
de SRC de date < dur (au plus len), chacune après les événements de même date. SRC est ramenée
au début. Si TRS change une date, SSort. Rend le nombre de copies insérées."
  (let ((dur (long-c dur)) (len (long-c len)))
    (if (or (null s) (null src) (<= dur 0) (<= len 0))
        0
        (let* ((d0 (partition-date s))
               (tete (faux-evenement (partition-next s)))
               (ins tete)
               (cur (partition-next s))
               (n 0)
               (change nil))
          (loop while (partition-prev src) do (pas-arriere src))
          (setf (partition-date src) 0)
          (loop for e = (partition-next src) then (lien e)
                while (and e (< (date-ev e) (u32 dur)) (< n len))
                do (when (retenu-p sel e)
                     (let ((c (MidiCopyEv e)))
                       (when c
                         (when trs
                           (let ((avant (date-ev c)))
                             (funcall trs c)
                             (when (/= avant (date-ev c)) (setf change t))))
                         (setf (date-ev c) (u32 (+ (date-ev c) d0)))
                         (loop while (and cur (>= (date-ev c) (date-ev cur)))
                               do (setf ins cur
                                        cur (lien cur)))
                         (incf n)
                         (setf (lien ins) c
                               (lien c) cur
                               ins c)))))
          (setf (partition-next s) (lien tete))
          (when change (SSort s))
          n))))

(defun SInsert (s src sel trs dur len)
  "0x3647 : ajoute dur à la date des événements après le curseur de S, puis SMix. SIC : SRC
n'est pas testée avant le décalage."
  (let ((d (long-c dur)))
    (if (or (null s) (<= d 0))
        0
        (progn
          (loop for e = (partition-next s) then (lien e)
                while e
                do (setf (date-ev e) (u32 (+ (date-ev e) d))))
          (SMix s src sel trs dur len)))))

;;; ------------------------------------------------------------------ transformations

(defun STransform (s trs sel dur len)
  "0x348a : applique TRS aux événements sélectionnés du segment. Ordre des arguments du binaire :
(s trs sel dur len) ; l'interface CFFI nommait les deux rappels à l'envers. Si une date change,
SSort. Rend le nombre d'événements transformés."
  (let ((dur (long-c dur)) (len (long-c len)) (n 0) (change nil))
    (if (or (null s) (null trs) (<= dur 0))
        0
        (let ((fin (u32 (+ dur (partition-date s)))))
          (loop for e = (partition-next s) then suivant
                for avant = (and e (date-ev e))
                for suivant = (and e (lien e))
                while (and e (< avant fin) (< n len))
                do (when (retenu-p sel e)
                     (incf n)
                     (funcall trs e)
                     (when (/= avant (date-ev e)) (setf change t))))
          (when change (SSort s))
          n))))

(defun cle-de-tri (date)
  "Clé du tri radix de SSort : la date elle-même sur ppc ; sur i386, la date aux octets
inversés, puisque la dernière passe y porte sur l'octet de poids faible."
  (if *tri-i386*
      (logior (ash (ldb (byte 8 0) date) 24) (ash (ldb (byte 8 8) date) 16)
              (ash (ldb (byte 8 16) date) 8) (ldb (byte 8 24) date))
      date))

(defun SSort (s)
  "0x331c : tri radix stable des événements par date (voir cle-de-tri). Ordre de départ : les
événements après le curseur, dans l'ordre, puis ceux d'avant, à l'envers. Le curseur revient
avant le premier événement de date >= l'ancienne date courante, qui est conservée."
  (let ((evs '()))
    (loop for e = (partition-next s) then (lien e) while e do (push e evs))
    (loop for e = (partition-prev s) then (lien e) while e do (push e evs))
    ;; Un tri radix à chiffres de poids faible d'abord est un tri stable sur la clé entière.
    (setf evs (stable-sort (nreverse evs) #'< :key (lambda (e) (cle-de-tri (date-ev e)))))
    (loop for (e . reste) on evs do (setf (lien e) (car reste)))
    (let ((d (midishare::s32 (partition-date s))))
      (setf (partition-prev s) nil
            (partition-next s) (first evs)
            (partition-pos s) 0
            (partition-date s) 0)
      (when (< d 0) (setf d 0))
      (loop while (and (partition-next s) (< (date-ev (partition-next s)) d))
            do (pas-avant s))
      (setf (partition-date s) d)))
  (values))

;;; ------------------------------------------------------------------ SMatchKeyOff

(defun meme-note-p (on off pitch)
  "Vrai si la note en attente ON correspond à la fin de note OFF (MatchOn)."
  (and on (= (pitch on) pitch) (= (port on) (port off)) (= (chan on) (chan off))))

(defun SMatchKeyOff (s)
  "0x30e0 : remplace chaque couple (KeyOn, KeyOff) par une note. Table de 512 cases indexée par
((pitch << 4) | chan) & 511, sondée vers le bas. Durée = (short)(date du KeyOff - date du KeyOn).
SIC : à la fin, curseur au bout, date courante 0. Rend le nombre de notes formées."
  (if (null s)
      0
      (let ((tab (make-array 512 :initial-element nil))
            (n 0)
            (libres 512))
        (loop while (partition-prev s) do (pas-arriere s))
        (setf (partition-date s) 0)
        (loop for e = (partition-next s)
              while e
              do (let ((type (midishare::ev-type e)))
                   (cond
                     ((and (= type typeKeyOn) (/= (vel e) 0))
                      (when (> libres 0)
                        (let ((k (logand (logior (ash (pitch e) 4) (chan e)) #x1FF)))
                          (loop while (aref tab k) do (setf k (logand (1- k) #x1FF)))
                          (decf libres)
                          (setf (aref tab k) e)))
                      (pas-avant s))
                     ((or (= type typeKeyOff) (and (= type typeKeyOn) (= (vel e) 0)))
                      (let* ((p (pitch e))
                             (cle (logand (logior (ash p 4) (chan e)) #x1FF))
                             (k (or (loop for k from cle downto 0
                                          when (meme-note-p (aref tab k) e p) return k)
                                    (loop for k from #x1FF above cle
                                          when (meme-note-p (aref tab k) e p) return k))))
                        (if (null k)
                            (pas-avant s)
                            (let ((on (aref tab k)))
                              (incf n)
                              (setf (aref tab k) nil)
                              (incf libres)
                              (setf (midishare::ev-type on) typeNote)
                              (midishare::poser-info-16 on 1 (u32 (- (date-ev e) (date-ev on))))
                              (setf (partition-next s) (lien e))))))
                     (t (pas-avant s)))))
        n)))

;;; ------------------------------------------------------------------ rappels d'origine
;;;
;;; Les rappels C de sélection et de transformation (cffi:defcallback c-select-int et
;;; c-transform-int) deviennent des fonctions Lisp, au corps inchangé.

;;...................................................................: c-select

(defvar *selection*)

(defun c-select-int (ev)
  (restart-case
      (handler-bind ((error
                      #'(lambda (c)
                          (declare (ignore c))
                          (invoke-restart 'callback-error-exit))))
        (if (or (null *selection*) (funcall *selection* ev)) 1 0))
    (callback-error-exit ()
      (format
       t "~&Caught error under c-select callback~%")
      (values))))

(defvar c-select #'c-select-int)

;;...................................................................: c-transform

(defvar *transformation*)

(defun c-transform-int (ev)
  (restart-case
      (handler-bind ((error
                      #'(lambda (c)
                          (declare (ignore c))
                          (invoke-restart 'callback-error-exit))))

        (funcall *transformation* ev))
    (callback-error-exit ()
      (format
       t "~&Caught error under c-transform callback~%")
      (values))))

(defvar c-transform #'c-transform-int)
