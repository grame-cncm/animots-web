;;;; -*- coding: utf-8 -*-
;;;; Paquets de l'émulation : MIDISHARE et ANIMOTS.
;;;;
;;;; MIDISHARE remplace le paquet que créait 1-MidiShare/0-MidiShare-CFFI.lisp. Sa liste
;;;; d'exports est celle de l'original (interface CFFI de Heinrich Taube, LLGPL), reprise telle
;;;; quelle : les fichiers CLCE conservés y accèdent par (use-package :midishare).
;;;;
;;;; ANIMOTS tient lieu de CL-USER, où LispWorks chargeait CLCE en 2013. Un paquet à part, qui
;;;; n'utilise que COMMON-LISP, évite les conflits de noms avec les paquets propres à LispWorks
;;;; ou à SBCL. Deux symboles de COMMON-LISP y sont masqués :
;;;;  - REVERSE : 1-TimeGenerators.lisp déclare SPECIAL une variable de ce nom, ce que SBCL
;;;;    refuse pour un symbole de COMMON-LISP. La fonction animots::reverse reste celle de CL.
;;;;  - RANDOM : pour pouvoir choisir le générateur (décision encore ouverte). Par défaut,
;;;;    animots::random est celui de l'implémentation, comme en 2013.

(defpackage :midishare
  (:use :common-lisp)
  (:nicknames :ms)
  (:export :typenote :typekeyon :typekeyoff :typekeypress
           :typectrlchange :typeprogchange :typechanpress :typepitchwheel
           :typepitchbend :typesongpos :typesongsel :typeclock :typestart
           :typecontinue :typestop :typetune :typeactivesens :typereset
           :typesysex :typestream :typeprivate :typeprocess :typedprocess
           :typeqframe :typectrl14b :typenonregparam :typeregparam
           :typeseqnum :typetextual :typecopyright :typeseqname
           :typeinstrname :typelyric :typemarker :typecuepoint
           :typechanprefix :typeendtrack :typetempo :typesmpteoffset
           :typetimesign :typekeysign :typespecific :typeportprefix
           :typercvalarm :typeapplalarm :typereserved :typedead
           :midierrspace :midierrrefnum :midierrbadtype :midierrindex
           :modemport :printerport :midiexternalsync :midisyncanyport
           :smpte24fr :smpte25fr :smpte29fr :smpte30fr :midiopenappl
           :midicloseappl :midichgname :midichgconnect :midiopenmodem
           :midiclosemodem :midiopenprinter :midicloseprinter
           :midisyncstart :midisyncstop :midichangesync :midiopendriver
           :midiclosedriver :midiaddslot :midiremoveslot
           :midichgslotconnect :midichgslotname :link :date :evtype :ref
           :port :chan :field :fieldslist :pitch :vel :dur :linkse
           :linkst :kpress :ctrl :param :num :prefix :tempo :seconds
           :subframes :valint :pgm :bend :clk :song :fields :text :fmsg
           :fcount :tsnum :tsdenom :tsclick :tsquarter :alteration
           :minor-scale :info :firstev :lastev :midishare :midigetversion
           :midicountappls :midigetindappl :midigetnamedappl :midiopen
           :midiclose :midigetname :midisetname :midigetinfo :midisetinfo
           :midinewfilter :midifreefilter :midiacceptchan
           :midiaccepttype :midiacceptport :midiisacceptedchan
           :midiisacceptedtype :midiisacceptedport :midigetfilter
           :midisetfilter :midigetrcvalarm :midisetrcvalarm
           :midigetapplalarm :midisetapplalarm :midiconnect
           :midiisconnected :midigetportstate :midisetportstate
           :midifreespace :midinewev :midicopyev :midifreeev :midisetfield
           :midigetfield :midiaddfield :midicountfields :midinewseq
           :midiaddseq :midifreeseq :midiclearseq :midiapplyseq
           :midigettime :midisendim :midisend :midisendat :midicountevs
           :midigetev :midiavailev :midiflushevs :midireadsync
           :midiwritesync :midicall :miditask :mididtask
           :midiforgettaskhdl :midiforgettask :midicountdtasks
           :midiflushdtasks :midiexec1dtask :midinewcell :midifreecell
           :miditotalspace :midigrowspace :midigetsyncinfo
           :midisetsyncmode :midigetexttime :midiint2exttime
           :midiext2inttime :miditime2smpte :midismpte2time
           :midicountdrivers :midigetinddriver :midigetdriverinfos
           :midigetindslot :midigetslotinfos :midiconnectslot
           :midiisslotconnected :midinewsmptelocation
           :midifreesmptelocation :midinewsyncinfo :midifreesyncinfo
           :nullptrp :nullptr :load-framework-bundle :get-fun-addr
           :midi-ev-ptr :midi-seq-ptr
           :add-startup-action :add-quit-action :midishare-framework
           ;; added api
           :midishare-receive :midishare-stop-receive
           ))

(defpackage :animots
  (:use :common-lisp)
  (:shadow #:random #:reverse))

;;; Deux fonctions de LispWorks que le code de 2013 appelle sans préfixe, parce que CL-USER
;;; utilise le paquet LISPWORKS : quit (bouton Quitter de Gerland) et lisp-image-name
;;; (6Enigma.lisp, pour situer les fichiers de la sortie Finale, inutilisée par Gerland).
;;; LispWorks : on importe les siennes. SBCL : des équivalents.
#+lispworks
(import '(lispworks:quit lispworks:lisp-image-name) :animots)

(in-package :animots)

#+sbcl
(defun quit (&rest arguments)
  "Équivalent SBCL de lispworks:quit : quitte l'image."
  (declare (ignore arguments))
  (sb-ext:exit))

#-lispworks
(defun lisp-image-name ()
  "Équivalent SBCL de lispworks:lisp-image-name : un chemin factice, comme dans le banc."
  "/animots/image/Contents/MacOS/Animots")

(defun reverse (seq)
  "La fonction REVERSE de Common Lisp, sous le nom masqué (voir l'en-tête)."
  (cl:reverse seq))

(defvar *random* nil
  "Générateur d'aléa de remplacement : NIL pour celui de l'implémentation, sinon une fonction
de (n) qui suit le contrat de CL:RANDOM.")

(defun random (n &optional (state *random-state*))
  "(random n) : entier dans [0, n) si n est entier, flottant sinon, par *RANDOM* s'il est donné."
  (if *random* (funcall *random* n) (cl:random n state)))
