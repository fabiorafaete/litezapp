package main

/*
   #include <stdlib.h>
   #include <stdbool.h>
   #include <stdint.h>
   #include "python/pythonptr.h"

   typedef void (*ptr_to_video_function)(char*, char*, unsigned char*, int);
   static inline void call_c_func_video(ptr_to_video_function ptr, char* uuid, char* callID, unsigned char* data, int size) {
       (ptr)(uuid, callID, data, size);
   }
*/
import "C"

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"runtime/debug"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	meowcaller "github.com/purpshell/meowcaller"
	mcmalgo "github.com/purpshell/meowcaller/audio/malgo"
	"go.mau.fi/whatsmeow"
	waBinary "go.mau.fi/whatsmeow/binary"
	"go.mau.fi/whatsmeow/types"
)

func init() {
	// LiteZapp (QL6): teto suave de 384 MiB para o coletor Go em PCs com 4 GB de RAM + Windows 11 + NVDA.
	debug.SetMemoryLimit(384 << 20)
}

type managedCall struct {
	mu          sync.Mutex
	uuid        string
	call        *meowcaller.Call
	inbound     bool
	player      *meowcaller.Player
	mic         meowcaller.AudioSource
	mix         *mixSom // LiteZapp: microfone + som do PC (litezapp_somdopc.go)
	spk         meowcaller.AudioSink
	video       *videoRelay
	videoSSRC   atomic.Uint32 // LiteZapp (G3): SSRC do participante exibido no palco (0 = aguarda 1º IDR)
	videoAlvoMu sync.RWMutex
	videoAlvo   string            // JID escolhido em CallMostrarVideoDe ("" = automático no 1º IDR)
	videoAlvoPn string            // JID equivalente (LID <-> PN) do participante escolhido
	videoSsrcId map[uint32]string // SSRC -> JID sem aparelho (libera palco se o participante sair)
	videoTempo  relogioVideo      // tempo real entre os quadros da câmera
	closed      bool
	cleanupOnce sync.Once    // LiteZapp: limpeza idempotente de sessão em todo encerramento
	limite      atomic.Int32 // LiteZapp: último connected-limit avisado ao Nim (evento "limit")
	maoPedida   atomic.Int32 // LiteZapp: o último pedido da sua mão daqui (0 = nenhum, 1 = abaixar, 2 = levantar)
}

// videoRelay entrega o H.264 recebido ao SetVideoCallback numa goroutine própria, para o
// receptor do meowcaller nunca esperar o cgo. Fila curta: se encher, descarta até o próximo IDR.
type videoRelay struct {
	frames   chan []byte
	stop     chan struct{}
	once     sync.Once
	cUUID    *C.char
	cCallID  *C.char
	waitIDR  atomic.Bool
	orient   atomic.Int32
	onOrient func(int)
	pedirIDR func() // quadro descartado à espera de um IDR: pede um ao outro lado
}

const videoRelayDepth = 4

func annexBHasIDR(au []byte) bool {
	for i := 0; i+3 < len(au); i++ {
		if au[i] != 0 || au[i+1] != 0 {
			continue
		}
		j := i + 2
		if au[j] == 0 {
			j++
		}
		if au[j] != 1 || j+1 >= len(au) {
			continue
		}
		switch au[j+1] & 0x1f {
		case 5, 7:
			return true
		}
		i = j
	}
	return false
}

func newVideoRelay(uuid, callID string, onOrient func(int), pedirIDR func()) *videoRelay {
	vr := &videoRelay{
		frames:   make(chan []byte, videoRelayDepth),
		stop:     make(chan struct{}),
		cUUID:    C.CString(uuid),
		cCallID:  C.CString(callID),
		onOrient: onOrient,
		pedirIDR: pedirIDR,
	}
	vr.orient.Store(-1)
	go vr.run()
	return vr
}

func (vr *videoRelay) run() {
	defer conterPanico("videoRelay.run", nil) // LiteZapp (C2)
	defer C.free(unsafe.Pointer(vr.cUUID))
	defer C.free(unsafe.Pointer(vr.cCallID))
	for {
		select {
		case <-vr.stop:
			return
		case au := <-vr.frames:
			videoCbMu.RLock()
			cb := globalVideoCb
			videoCbMu.RUnlock()
			if cb == nil || len(au) == 0 {
				continue
			}
			C.call_c_func_video(cb, vr.cUUID, vr.cCallID, (*C.uchar)(unsafe.Pointer(&au[0])), C.int(len(au)))
		}
	}
}

func (vr *videoRelay) WriteVideo(au []byte) error {
	if len(au) == 0 {
		return nil
	}
	idr := annexBHasIDR(au)
	if vr.waitIDR.Load() {
		if !idr {
			vr.pedirIDR()
			return nil
		}
		vr.waitIDR.Store(false)
	}
	select {
	case vr.frames <- bytes.Clone(au):
		return nil
	default:
	}
	if !idr {
		vr.waitIDR.Store(true)
		vr.pedirIDR()
		return nil
	}
	for {
		select {
		case <-vr.frames:
			continue
		default:
		}
		break
	}
	select {
	case vr.frames <- bytes.Clone(au):
	default:
		vr.waitIDR.Store(true)
		vr.pedirIDR()
	}
	return nil
}

func (vr *videoRelay) SetOrientation(o int) {
	if int(vr.orient.Swap(int32(o))) != o && vr.onOrient != nil {
		vr.onOrient(o)
	}
}

func (vr *videoRelay) resetForNextIDR() {
	if vr == nil {
		return
	}
	vr.waitIDR.Store(true)
	for {
		select {
		case <-vr.frames:
			continue
		default:
			return
		}
	}
}

func (vr *videoRelay) Close() error {
	vr.once.Do(func() { close(vr.stop) })
	return nil
}

var (
	callCbMu     sync.RWMutex
	globalCallCb C.ptr_to_python_function_string

	videoCbMu     sync.RWMutex
	globalVideoCb C.ptr_to_video_function

	callsMu     sync.Mutex
	callClients = make(map[string]*meowcaller.Client)
	activeCalls = make(map[string]map[string]*managedCall)
	latestCall  = make(map[string]string)
)

func boolFlag(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

// LiteZapp (C2): contém panics nos exports C e goroutines da DLL para nunca derrubar o processo Nim nem o NVDA.
func registrarPanicoChamada(onde string, r any) {
	lg := logChamada()
	lg.Error().Str("where", onde).Interface("panic", r).Bytes("stack", debug.Stack()).
		Msg("LiteZapp: panic contido na DLL de chamadas")
}

func conterPanico(onde string, ret **C.char) {
	if r := recover(); r != nil {
		registrarPanicoChamada(onde, r)
		if ret != nil && *ret == nil {
			*ret = C.CString(fmt.Sprintf("ERR: falha interna na DLL (%s)", onde))
		}
	}
}

func sanitizeField(s string) string {
	r := strings.NewReplacer("|", "/", "\r", " ", "\n", " ")
	return strings.TrimSpace(r.Replace(s))
}

func callPhaseName(p meowcaller.CallPhase) string {
	switch p {
	case meowcaller.CallPhaseIdle:
		return "idle"
	case meowcaller.CallPhaseCalling:
		return "calling"
	case meowcaller.CallPhaseRinging:
		return "ringing"
	case meowcaller.CallPhaseConnecting:
		return "connecting"
	case meowcaller.CallPhaseActive:
		return "active"
	case meowcaller.CallPhaseEnded:
		return "ended"
	case meowcaller.CallPhaseWaitingRoom:
		return "waiting_room"
	default:
		return fmt.Sprintf("phase_%d", int(p))
	}
}

func emitCallEvent(uuid, event, callID, peer string, video, muted bool, detail string) {
	callCbMu.RLock()
	cb := globalCallCb
	callCbMu.RUnlock()
	if cb == nil {
		return
	}
	payload := fmt.Sprintf("%s|%s|%s|%s|%s|%s",
		sanitizeField(event),
		sanitizeField(callID),
		sanitizeField(peer),
		boolFlag(video),
		boolFlag(muted),
		sanitizeField(detail),
	)
	cUUID := C.CString(uuid)
	cPayload := C.CString(payload)
	defer C.free(unsafe.Pointer(cUUID))
	defer C.free(unsafe.Pointer(cPayload))
	C.call_c_func_string(cb, cUUID, cPayload)
}

func (mc *managedCall) closeAudio() {
	mc.mu.Lock()
	if mc.closed {
		mc.mu.Unlock()
		return
	}
	mc.closed = true
	player := mc.player
	mic := mc.mic
	spk := mc.spk
	vr := mc.video
	mc.player = nil
	mc.mic = nil
	mc.mix = nil
	mc.spk = nil
	mc.video = nil
	mc.mu.Unlock()
	soltarAlcasSomPc(mc)

	if vr != nil {
		_ = vr.Close()
	}

	if player != nil {
		player.Stop()
	} else if mic != nil {
		_ = mic.Close()
	}
	if spk != nil {
		if closer, ok := spk.(io.Closer); ok {
			_ = closer.Close()
		}
	}
}

// cleanupCallSession (LiteZapp) garante teardown idempotente de áudio/vídeo e remoção da chamada ativa.
func cleanupCallSession(mc *managedCall) {
	if mc == nil {
		return
	}
	mc.cleanupOnce.Do(func() {
		mc.closeAudio()
		if mc.call != nil {
			removeManagedCall(mc)
		}
	})
}

func (mc *managedCall) attachAudio() error {
	mc.mu.Lock()
	if mc.closed || (mc.mic != nil && mc.spk != nil) {
		mc.mu.Unlock()
		return nil
	}
	mc.mu.Unlock()

	mic, spk, err := abrirAudio()
	if err != nil {
		return err
	}
	mc.usarAudio(mic, spk)
	return nil
}

// abrirAudio (Q6c) abre microfone e alto-falante num único contexto miniaudio em tempo real.
func abrirAudio() (meowcaller.AudioSource, meowcaller.AudioSink, error) {
	mic, spk, err := mcmalgo.Dispositivos()
	if err != nil {
		return nil, nil, fmt.Errorf("erro ao abrir dispositivo de audio: %w", err)
	}
	return mic, spk, nil
}

func fecharAudio(mic meowcaller.AudioSource, spk meowcaller.AudioSink) {
	_ = mic.Close()
	if closer, ok := spk.(io.Closer); ok {
		_ = closer.Close()
	}
}

// usarAudio liga os dispositivos já abertos à ligação, ou os fecha se ela acabou nesse meio-tempo.
func (mc *managedCall) usarAudio(mic meowcaller.AudioSource, spk meowcaller.AudioSink) {
	mc.mu.Lock()
	defer mc.mu.Unlock()
	if mc.closed {
		fecharAudio(mic, spk)
		return
	}
	mc.mic = mic
	mc.mix = newMixSom(mic)
	mc.spk = spk
	mc.player = mc.call.Play(mc.mix)
	mc.call.Receive(spk)
}

func chaveJidVideo(s string) string {
	t := strings.ToLower(strings.TrimSpace(s))
	if t == "" {
		return ""
	}
	arroba := strings.LastIndexByte(t, '@')
	usuario, dominio := t, "s.whatsapp.net"
	if arroba >= 0 {
		usuario = t[:arroba]
		dominio = t[arroba+1:]
	}
	if dois := strings.IndexByte(usuario, ':'); dois >= 0 {
		usuario = usuario[:dois]
	}
	if dominio == "c.us" {
		dominio = "s.whatsapp.net"
	}
	if usuario == "" {
		return ""
	}
	return usuario + "@" + dominio
}

func (mc *managedCall) attachVideo() {
	c := mc.call
	callID := c.ID()
	vr := newVideoRelay(mc.uuid, callID, func(o int) {
		emitCallEvent(mc.uuid, "video_orient", callID, c.Peer().String(), c.IsReceivingVideo(), c.IsMuted(), fmt.Sprint(o))
	}, func() { c.RequestRemoteKeyframe(mc.videoSSRC.Load()) })
	mc.mu.Lock()
	if mc.closed || mc.video != nil {
		mc.mu.Unlock()
		_ = vr.Close()
		return
	}
	mc.video = vr
	mc.mu.Unlock()

	// LiteZapp (G3): filtra o H.264 por SSRC do participante em chamadas de grupo (fixa no 1º IDR; CallMostrarVideoDe
	// troca para outro participante no próximo IDR), evitando misturar fluxos H.264 distintos no mesmo decodificador.
	c.OnParticipantVideoFrame(func(f meowcaller.ParticipantVideoFrame) {
		if len(f.AccessUnit) == 0 {
			return
		}
		remetente := chaveJidVideo(f.Sender.ToNonAD().String())
		if remetente == "" {
			remetente = chaveJidVideo(f.Device.ToNonAD().String())
		}
		if remetente != "" && f.SSRC != 0 {
			mc.videoAlvoMu.Lock()
			if mc.videoSsrcId == nil {
				mc.videoSsrcId = make(map[uint32]string)
			}
			mc.videoSsrcId[f.SSRC] = remetente
			mc.videoAlvoMu.Unlock()
		}

		_, emGrupo := c.GroupState()
		if !emGrupo {
			cur := mc.videoSSRC.Load()
			if cur == 0 {
				if !annexBHasIDR(f.AccessUnit) {
					c.RequestRemoteKeyframe(f.SSRC)
					return
				}
				mc.videoSSRC.CompareAndSwap(0, f.SSRC)
			} else if cur != f.SSRC {
				if !annexBHasIDR(f.AccessUnit) {
					c.RequestRemoteKeyframe(f.SSRC)
					return
				}
				mc.videoSSRC.Store(f.SSRC)
				vr.resetForNextIDR()
			}
			if mc.videoSSRC.Load() != f.SSRC {
				return
			}
		} else {
			mc.videoAlvoMu.RLock()
			alvo, alvoPn := mc.videoAlvo, mc.videoAlvoPn
			mc.videoAlvoMu.RUnlock()

			if alvo != "" {
				if remetente == "" || (remetente != alvo && (alvoPn == "" || remetente != alvoPn)) {
					return
				}
				if mc.videoSSRC.Load() != f.SSRC {
					if !annexBHasIDR(f.AccessUnit) {
						c.RequestRemoteKeyframe(f.SSRC)
						return
					}
					mc.videoSSRC.Store(f.SSRC)
				}
			} else {
				cur := mc.videoSSRC.Load()
				if cur == 0 {
					if !annexBHasIDR(f.AccessUnit) {
						c.RequestRemoteKeyframe(f.SSRC)
						return
					}
					if mc.videoSSRC.CompareAndSwap(0, f.SSRC) && remetente != "" {
						emitCallEvent(mc.uuid, "video_peer", callID, remetente, true, c.IsMuted(), "")
					}
				}
				if mc.videoSSRC.Load() != f.SSRC {
					return
				}
			}
		}

		if f.Orientation >= 0 {
			vr.SetOrientation(f.Orientation)
		}
		_ = vr.WriteVideo(f.AccessUnit)
	})
}

func storeManagedCall(mc *managedCall) {
	callsMu.Lock()
	defer callsMu.Unlock()
	m := activeCalls[mc.uuid]
	if m == nil {
		m = make(map[string]*managedCall)
		activeCalls[mc.uuid] = m
	}
	m[mc.call.ID()] = mc
	latestCall[mc.uuid] = mc.call.ID()
}

func findManagedCall(uuid, callID string) *managedCall {
	callsMu.Lock()
	defer callsMu.Unlock()
	m := activeCalls[uuid]
	if m == nil {
		return nil
	}
	if callID != "" {
		return m[callID]
	}
	if lid := latestCall[uuid]; lid != "" {
		if mc := m[lid]; mc != nil {
			return mc
		}
	}
	for _, mc := range m {
		return mc
	}
	return nil
}

// LiteZapp: remove só esta sessão. Entrar de novo numa chamada em grupo usa o mesmo call ID, e a limpeza
// atrasada da sessão anterior não pode apagar a nova.
func removeManagedCall(mc *managedCall) {
	uuid, callID := mc.uuid, mc.call.ID()
	callsMu.Lock()
	defer callsMu.Unlock()
	m := activeCalls[uuid]
	if m != nil {
		if atual := m[callID]; atual != nil && atual != mc {
			return
		}
		delete(m, callID)
		if len(m) == 0 {
			delete(activeCalls, uuid)
		}
	}
	if latestCall[uuid] == callID {
		delete(latestCall, uuid)
		for k := range m {
			latestCall[uuid] = k
			break
		}
	}
}

func wireCallListeners(mc *managedCall) {
	c := mc.call
	callID := c.ID()
	peer := c.Peer().String()
	video := c.IsVideo()

	c.OnStateChange(func(phase meowcaller.CallPhase) {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "state", callID, p, c.IsVideo(), c.IsMuted(), callPhaseName(phase))
	})

	c.OnPeerAccept(func() {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "peer_accept", callID, p, c.IsVideo(), c.IsMuted(), "")
	})

	c.OnReady(func() {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "ready", callID, p, c.IsVideo(), c.IsMuted(), "media")
	})

	c.OnMuteState(func(muted bool) {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "mute", callID, p, c.IsVideo(), muted, "")
	})

	// LiteZapp: lista da chamada em grupo ("jid,pn,estado;...") e mudo de cada participante.
	c.OnGroupState(func(s meowcaller.GroupCallState) {
		// LiteZapp (G3): se o participante com vídeo automático saiu da chamada, solta o SSRC para o próximo IDR.
		if cur := mc.videoSSRC.Load(); cur != 0 {
			mc.videoAlvoMu.RLock()
			dono := mc.videoSsrcId[cur]
			manual := mc.videoAlvo != ""
			mc.videoAlvoMu.RUnlock()
			if !manual && dono != "" {
				conectado := false
				for _, p := range s.Participants {
					if p.State == "connected" &&
						(chaveJidVideo(p.JID.ToNonAD().String()) == dono || chaveJidVideo(p.PN.ToNonAD().String()) == dono) {
						conectado = true
						break
					}
				}
				if !conectado && mc.videoSSRC.CompareAndSwap(cur, 0) {
					mc.mu.Lock()
					vr := mc.video
					mc.mu.Unlock()
					vr.resetForNextIDR()
				}
			}
		}
		emitirLimite(mc) // LiteZapp: limite de pessoas informado pelo servidor (litezapp_linkchamada.go)
		emitCallEvent(mc.uuid, "group", callID, peer, c.IsVideo(), c.IsMuted(), rosterTexto(mc.uuid, s))
	})

	c.OnParticipantMute(func(from types.JID, muted bool) {
		emitCallEvent(mc.uuid, "pmute", callID, from.String(), c.IsVideo(), muted, "")
	})

	// LiteZapp: a conexão desta ponta caiu e está sendo refeita ("1") ou voltou ("0").
	c.OnReconnecting(func(on bool) {
		emitCallEvent(mc.uuid, "reconnect", callID, peer, c.IsVideo(), c.IsMuted(), boolFlag(on))
	})

	c.OnVideoState(func(s meowcaller.VideoState) {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "video", callID, p, s.Active || s.Upgrade, c.IsMuted(),
			fmt.Sprintf("%d,%d,%s", s.Raw, s.Orientation, boolFlag(s.Upgrade)))
	})

	c.OnVideoKeyframeRequest(func() {
		emitCallEvent(mc.uuid, "keyframe", callID, peer, true, c.IsMuted(), "")
	})

	c.OnEnd(func(reason string) {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		cleanupCallSession(mc)
		emitCallEvent(mc.uuid, "ended", callID, p, video, false, reason)
	})

	wireLinkListeners(mc) // LiteZapp: sala de espera e mão levantada (litezapp_linkchamada.go)

	if !mc.inbound {
		wireCodecWarning(mc)
	}
}

func wireCodecWarning(mc *managedCall) {
	c := mc.call
	callID := c.ID()
	peer := c.Peer().String()
	// LiteZapp (QL1): avisa o usuário caso o servidor negocie codec diferente de MLow (use_mlow_codec_v1=false).
	c.OnUnsupportedCodec(func(codec string) {
		p := c.Peer().String()
		if p == "" {
			p = peer
		}
		emitCallEvent(mc.uuid, "codec_warn", callID, p, c.IsVideo(), c.IsMuted(), codec)
	})
}

func registerCallClient(uuid string, wa *whatsmeow.Client) {
	if wa == nil {
		return
	}
	registrarHistoricoLigacoes(uuid, wa)
	registrarNomesDaChamada(wa)
	cc := meowcaller.NewClient(wa, meowcaller.WithLogger(logChamada())) // LiteZapp: log/chamada_*.txt
	if err := espiarNosDeChamada(wa); err != nil { // depois da meowcaller: os nomes da lista e da sala de espera
		lg := logChamada()
		lg.Error().Err(err).Msg("LiteZapp: nomes da chamada indisponíveis")
	}
	cc.OnIncomingCall(func(c *meowcaller.Call) {
		if c == nil {
			return
		}
		mc := &managedCall{
			uuid:    uuid,
			call:    c,
			inbound: true,
		}
		storeManagedCall(mc)
		wireCallListeners(mc)
		mc.attachVideo()
		emitCallEvent(uuid, "incoming", c.ID(), c.Peer().String(), c.IsVideo(), false, "")
		wireCodecWarning(mc)
	})

	// LiteZapp: chamada em grupo que continua depois que você saiu (ou não atendeu): "joinable" com a lista de
	// quem segue nela; "joinable_end" quando acabou ou você entrou de novo. Peer = quem criou a chamada.
	cc.OnJoinableCall(func(j meowcaller.JoinableCall, active bool) {
		ev := "joinable_end"
		if active {
			ev = "joinable"
		}
		texto := rosterTexto(uuid, meowcaller.GroupCallState{Participants: j.Participants})
		emitCallEvent(uuid, ev, j.CallID, j.Creator.String(), j.Video, false, texto)
	})

	callsMu.Lock()
	callClients[uuid] = cc
	callsMu.Unlock()
}

// CallJoin entra de novo numa chamada em grupo em andamento (evento "joinable"), sob o mesmo call ID.
// NULL = entrando; "ERR: ..." = motivo ("no longer active" = a chamada acabou).
//
//export CallJoin
func CallJoin(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallJoin", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	cid := strings.TrimSpace(C.GoString(callID))
	cc := lookupCallClient(uuid)
	if cc == nil {
		return C.CString("ERR: modulo de chamada nao inicializado para esta sessao")
	}
	// O pedido ao servidor e a abertura do áudio correm juntos: nenhum depende do outro. O áudio fica nesta
	// thread, como nas outras ligações.
	type entrada struct {
		mc  *managedCall
		err error
	}
	pedido := make(chan entrada, 1)
	go func() {
		r := entrada{err: errors.New("falha interna ao entrar na ligação")}
		defer func() { pedido <- r }()
		defer conterPanico("CallJoin (pedido)", nil)
		r.mc, r.err = entrarNaLigacao(cc, uuid, cid)
	}()
	mic, spk, errAudio := abrirAudio()
	r := <-pedido
	if r.err != nil {
		if errAudio == nil {
			fecharAudio(mic, spk)
		}
		return C.CString("ERR: " + r.err.Error())
	}
	call := r.mc.call
	if errAudio != nil {
		_ = call.Hangup()
		cleanupCallSession(r.mc)
		return C.CString("ERR: " + errAudio.Error())
	}
	r.mc.usarAudio(mic, spk)
	emitCallEvent(uuid, "state", call.ID(), call.Peer().String(), call.IsVideo(), call.IsMuted(), callPhaseName(call.State()))
	return nil
}

// entrarNaLigacao pergunta quem está na ligação e entra nela (consulta da sala e <accept>, nesta ordem).
func entrarNaLigacao(cc *meowcaller.Client, uuid, cid string) (*managedCall, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	call, err := cc.RejoinCall(ctx, cid)
	if err != nil {
		return nil, err
	}
	mc := &managedCall{uuid: uuid, call: call, inbound: true}
	storeManagedCall(mc)
	wireCallListeners(mc)
	mc.attachVideo()
	if err = call.Answer(); err != nil {
		_ = call.Hangup()
		cleanupCallSession(mc)
		return nil, err
	}
	return mc, nil
}

func cleanupCallClient(uuid string) {
	callsMu.Lock()
	delete(callClients, uuid)
	m := activeCalls[uuid]
	delete(activeCalls, uuid)
	delete(latestCall, uuid)
	callsMu.Unlock()

	for _, mc := range m {
		if mc.call != nil {
			if mc.inbound && mc.call.State() == meowcaller.CallPhaseRinging {
				_ = mc.call.Reject()
			} else {
				_ = mc.call.Hangup()
			}
		}
		cleanupCallSession(mc)
	}
}

func lookupCallClient(uuid string) *meowcaller.Client {
	callsMu.Lock()
	defer callsMu.Unlock()
	return callClients[uuid]
}

//export SetCallCallback
func SetCallCallback(cb C.ptr_to_python_function_string) {
	defer conterPanico("SetCallCallback", nil) // LiteZapp (C2)
	callCbMu.Lock()
	globalCallCb = cb
	callCbMu.Unlock()
}

//export CallStart
func CallStart(id *C.char, target *C.char, video C.bool) (ret *C.char) {
	defer conterPanico("CallStart", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	targetStr := strings.TrimSpace(C.GoString(target))
	cc := lookupCallClient(uuid)
	if cc == nil {
		return C.CString("ERR: modulo de chamada nao inicializado para esta sessao")
	}
	if targetStr == "" {
		return C.CString("ERR: destinatario invalido")
	}

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	var (
		call *meowcaller.Call
		err  error
	)
	if pessoas := strings.Split(targetStr, ","); len(pessoas) > 1 { // LiteZapp: ligação em grupo sem grupo do WhatsApp
		call, err = cc.GroupCallWithOptions(ctx, pessoas, meowcaller.GroupCallOptions{Video: bool(video)})
	} else if strings.HasSuffix(targetStr, "@g.us") {
		call, err = cc.GroupCallByIDWithOptions(ctx, targetStr, meowcaller.GroupCallOptions{
			Video: bool(video),
		})
	} else {
		call, err = cc.CallWithOptions(ctx, targetStr, meowcaller.CallOptions{
			Video: bool(video),
		})
	}
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}

	mc := &managedCall{
		uuid:    uuid,
		call:    call,
		inbound: false,
	}
	storeManagedCall(mc)
	wireCallListeners(mc)
	mc.attachVideo()

	if err := mc.attachAudio(); err != nil {
		_ = call.Hangup()
		cleanupCallSession(mc)
		return C.CString("ERR: " + err.Error())
	}

	emitCallEvent(uuid, "state", call.ID(), targetStr, call.IsVideo(), call.IsMuted(), callPhaseName(call.State()))
	return C.CString(call.ID())
}

//export CallAnswer
func CallAnswer(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallAnswer", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	cid := strings.TrimSpace(C.GoString(callID))
	mc := findManagedCall(uuid, cid)
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa encontrada")
	}
	// LiteZapp (Q6b): envia o <accept> e inicia o handshake DTLS com o relay enquanto o WASAPI abre na thread MTA.
	if err := mc.call.Answer(); err != nil {
		cleanupCallSession(mc)
		return C.CString("ERR: " + err.Error())
	}
	if err := mc.attachAudio(); err != nil {
		_ = mc.call.Hangup()
		cleanupCallSession(mc)
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

//export CallHangup
func CallHangup(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallHangup", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	cid := strings.TrimSpace(C.GoString(callID))
	mc := findManagedCall(uuid, cid)
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa para encerrar")
	}
	var err error
	if mc.inbound && mc.call.State() == meowcaller.CallPhaseRinging {
		err = mc.call.Reject()
	} else {
		err = mc.call.Hangup()
	}
	cleanupCallSession(mc)
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

//export CallSetMute
func CallSetMute(id *C.char, callID *C.char, muted C.bool) (ret *C.char) {
	defer conterPanico("CallSetMute", &ret) // LiteZapp (C2)
	uuid := C.GoString(id)
	cid := strings.TrimSpace(C.GoString(callID))
	mc := findManagedCall(uuid, cid)
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	m := bool(muted)
	if err := mc.call.SetMuted(m); err != nil {
		return C.CString("ERR: " + err.Error())
	}
	mc.mu.Lock()
	defer mc.mu.Unlock()
	if !m && mc.mix != nil && mc.mix.micMudo.Load() {
		mc.mix.descartarCaptado() // antes de micMudo e do Resume: o que foi captado no mudo nunca é lido
	}
	// Com o som do PC compartilhado, o mudo só zera o microfone (dentro do mixSom); o Player segue tocando.
	compartilhando := false
	if mc.mix != nil {
		mc.mix.micMudo.Store(m)
		compartilhando = mc.mix.compartilhando()
	}
	if mc.player != nil {
		if m && !compartilhando {
			mc.player.Pause()
		} else {
			mc.player.Resume()
		}
	}
	return nil
}

// rosterTexto: "jid,pn,estado[,1];..." (JIDs sem aparelho), sem o próprio usuário. Os campos não têm "," nem ";".
// O 4º campo, "1", só aparece com a mão levantada.
func rosterTexto(uuid string, s meowcaller.GroupCallState) string {
	euLID, euPN := meusJids(uuid)
	partes := make([]string, 0, len(s.Participants))
	limpar := strings.NewReplacer(",", " ", ";", " ")
	for _, p := range s.Participants {
		jid := p.JID.ToNonAD().String()
		pn := ""
		if !p.PN.IsEmpty() {
			pn = p.PN.ToNonAD().String()
		} else if cli := clientFor(uuid); cli != nil && cli.Store != nil && cli.Store.LIDs != nil &&
			p.JID.Server == types.HiddenUserServer {
			// LiteZapp: sem o telefone na lista, o da agenda de LIDs; a janela casa o convite (feito pelo número).
			if alt, err := cli.Store.LIDs.GetPNForLID(context.Background(), p.JID.ToNonAD()); err == nil && !alt.IsEmpty() {
				pn = alt.ToNonAD().String()
			}
		}
		if ehEu(euLID, euPN, jid, pn) {
			continue
		}
		// jid,pn,estado,mão,nome que a pessoa definiu (perfil ou o digitado no navegador),convidado (sem conta)
		pnJID, _ := types.ParseJID(pn) // o da lista ou o da agenda de LIDs
		nome := nomeProprioDe(uuid, p.JID, pnJID)
		partes = append(partes, jid+","+pn+","+limpar.Replace(p.State)+","+boolFlag(p.HandRaised)+","+nome+","+
			boolFlag(ehConvidado(p.JID, pnJID)))
	}
	return strings.Join(partes, ";")
}

// CallAddParticipant convida mais uma pessoa para a ligação já atendida. Numa ligação 1:1 isso a transforma em
// chamada em grupo. Quem já está na lista sem ter atendido recebe o toque de novo. Alvo: número, @s.whatsapp.net
// ou @lid. NULL = convite enviado; "ERR: ..." = motivo ("already connected" = já está na chamada).
//
// limiteChamadaGrupo é o connected-limit do servidor para chamada em grupo (você incluído).
const limiteChamadaGrupo = 32

//export CallAddParticipant
func CallAddParticipant(id *C.char, callID *C.char, target *C.char) (ret *C.char) {
	defer conterPanico("CallAddParticipant", &ret) // LiteZapp (C2)
	mc := findManagedCall(C.GoString(id), strings.TrimSpace(C.GoString(callID)))
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	alvo := strings.TrimSpace(C.GoString(target))
	if alvo == "" {
		return C.CString("ERR: destinatario invalido")
	}
	// LiteZapp: limite da chamada em grupo (o do servidor; sem ele, 32 pessoas, contando você), também na DLL.
	if st, ok := mc.call.GroupState(); ok && len(st.Participants) >= limiteDaChamada(mc.call) {
		return C.CString("ERR: call is full")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	err := mc.call.AddParticipant(ctx, alvo)
	if err != nil && strings.Contains(err.Error(), "already in the call roster") {
		// Convidado antes e não atendeu: o servidor ainda o tem na lista da chamada. Toca de novo para ele.
		err = mc.call.RingParticipant(ctx, alvo)
	}
	if err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

//export SetVideoCallback
func SetVideoCallback(cb C.ptr_to_video_function) {
	defer conterPanico("SetVideoCallback", nil) // LiteZapp (C2)
	videoCbMu.Lock()
	globalVideoCb = cb
	videoCbMu.Unlock()
}

func videoOp(id, callID *C.char, op func(*meowcaller.Call) error) *C.char {
	mc := findManagedCall(C.GoString(id), strings.TrimSpace(C.GoString(callID)))
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	if err := op(mc.call); err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}

//export CallStartVideo
func CallStartVideo(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallStartVideo", &ret) // LiteZapp (C2)
	return videoOp(id, callID, (*meowcaller.Call).StartVideo)
}

//export CallAcceptVideo
func CallAcceptVideo(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallAcceptVideo", &ret) // LiteZapp (C2)
	return videoOp(id, callID, (*meowcaller.Call).AcceptVideo)
}

//export CallStopVideo
func CallStopVideo(id *C.char, callID *C.char) (ret *C.char) {
	defer conterPanico("CallStopVideo", &ret) // LiteZapp (C2)
	return videoOp(id, callID, (*meowcaller.Call).StopVideo)
}

// CallMostrarVideoDe escolhe qual participante da chamada em grupo terá o vídeo exibido no palco
// ("" = automático no primeiro IDR). Aceita "jid" ou "jid,pn" e reinicia a espera pelo próximo IDR.
//
//export CallMostrarVideoDe
func CallMostrarVideoDe(id *C.char, callID *C.char, participant *C.char) (ret *C.char) {
	defer conterPanico("CallMostrarVideoDe", &ret) // LiteZapp (C2/G3)
	uuid := C.GoString(id)
	cid := strings.TrimSpace(C.GoString(callID))
	mc := findManagedCall(uuid, cid)
	if mc == nil || mc.call == nil {
		return C.CString("ERR: nenhuma chamada ativa")
	}
	bruto := strings.TrimSpace(C.GoString(participant))
	var alvo, alvoPn string
	if bruto != "" {
		partes := strings.SplitN(bruto, ",", 2)
		alvo = chaveJidVideo(partes[0])
		if len(partes) == 2 {
			alvoPn = chaveJidVideo(partes[1])
		}
		if alvo == "" && alvoPn != "" {
			alvo, alvoPn = alvoPn, ""
		}
		if alvo != "" && alvoPn == "" {
			if cli := clientFor(uuid); cli != nil && cli.Store != nil && cli.Store.LIDs != nil {
				if j, err := types.ParseJID(alvo); err == nil {
					switch j.Server {
					case types.HiddenUserServer:
						if pn, err := cli.Store.LIDs.GetPNForLID(context.Background(), j.ToNonAD()); err == nil && !pn.IsEmpty() {
							alvoPn = chaveJidVideo(pn.ToNonAD().String())
						}
					case types.DefaultUserServer:
						if lid, err := cli.Store.LIDs.GetLIDForPN(context.Background(), j.ToNonAD()); err == nil && !lid.IsEmpty() {
							alvoPn = chaveJidVideo(lid.ToNonAD().String())
						}
					}
				}
			}
		}
	}
	mc.videoAlvoMu.Lock()
	mc.videoAlvo = alvo
	mc.videoAlvoPn = alvoPn
	mc.videoAlvoMu.Unlock()

	mc.videoSSRC.Store(0)
	mc.mu.Lock()
	vr := mc.video
	mc.mu.Unlock()
	vr.resetForNextIDR()
	// Pede já o IDR de quem foi escolhido; enquanto ele não vier, attachVideo repete o pedido a cada quadro.
	for _, ssrc := range mc.ssrcsDoVideo(alvo, alvoPn) {
		mc.call.RequestRemoteKeyframe(ssrc)
	}

	return nil
}

// ssrcsDoVideo devolve os fluxos de vídeo já vistos de um participante, por qualquer uma das duas identidades.
func (mc *managedCall) ssrcsDoVideo(alvo, alvoPn string) []uint32 {
	mc.videoAlvoMu.RLock()
	defer mc.videoAlvoMu.RUnlock()
	var out []uint32
	for ssrc, dono := range mc.videoSsrcId {
		if dono != "" && (dono == alvo || dono == alvoPn) {
			out = append(out, ssrc)
		}
	}
	return out
}

// CallPedirQuadroChave: a janela descartou vídeo recebido (tubo do player cheio ou reaberto) e espera um IDR.
// Pode vir de dentro do SetVideoCallback. 0 = pedido, 1 = sem chamada.
//
//export CallPedirQuadroChave
func CallPedirQuadroChave(id *C.char, callID *C.char) (ret C.int) {
	defer func() {
		if r := recover(); r != nil {
			registrarPanicoChamada("CallPedirQuadroChave", r)
			ret = 1
		}
	}()
	mc := findManagedCall(C.GoString(id), C.GoString(callID))
	if mc == nil || mc.call == nil {
		return 1
	}
	mc.call.RequestRemoteKeyframe(mc.videoSSRC.Load())
	return 0
}

//export CallSetVideoEnabled
func CallSetVideoEnabled(id *C.char, callID *C.char, enabled C.int) (ret *C.char) {
	defer conterPanico("CallSetVideoEnabled", &ret) // LiteZapp (C2)
	return videoOp(id, callID, func(c *meowcaller.Call) error { return c.SetVideoEnabled(enabled != 0) })
}

// CallSendVideo devolve um código em vez de string: roda a cada quadro e não deve alocar.
// 0 = enviado, 1 = sem chamada, 2 = chamada ainda sem mídia de vídeo, 3 = quadro vazio.
//
//export CallSendVideo
func CallSendVideo(id *C.char, callID *C.char, data *C.uchar, length C.int) (ret C.int) {
	defer func() {
		if r := recover(); r != nil {
			registrarPanicoChamada("CallSendVideo", r)
			ret = 1
		}
	}()
	if data == nil || length <= 0 {
		return 3
	}
	mc := findManagedCall(C.GoString(id), C.GoString(callID))
	if mc == nil || mc.call == nil {
		return 1
	}
	if err := mc.call.SendVideoWithDuration(C.GoBytes(unsafe.Pointer(data), length), mc.videoTempo.passo(time.Now())); err != nil {
		return 2
	}
	return 0
}

//export SendNodeJSON
func SendNodeJSON(id *C.char, tag *C.char, attrsJSON *C.char, contentBytes *C.uchar, contentSize C.int) (ret *C.char) {
	defer conterPanico("SendNodeJSON", &ret) // LiteZapp (C2)
	client := getClient(id)
	if client == nil {
		return C.CString("ERR: client not found for the given uuid")
	}
	nodeTag := strings.TrimSpace(C.GoString(tag))
	if nodeTag == "" {
		return C.CString("ERR: tag do node vazia")
	}
	attrs := waBinary.Attrs{}
	rawJSON := strings.TrimSpace(C.GoString(attrsJSON))
	if rawJSON != "" {
		var parsed map[string]any
		if err := json.Unmarshal([]byte(rawJSON), &parsed); err != nil {
			return C.CString("ERR: JSON de atributos invalido: " + err.Error())
		}
		for k, v := range parsed {
			switch s := v.(type) {
			case string:
				if (k == "to" || k == "from" || k == "jid" || k == "participant" || k == "creator" || k == "call-creator") && strings.Contains(s, "@") {
					if jid, err := types.ParseJID(s); err == nil {
						attrs[k] = jid
						continue
					}
				}
				attrs[k] = s
			default:
				attrs[k] = v
			}
		}
	}
	node := waBinary.Node{
		Tag:   nodeTag,
		Attrs: attrs,
	}
	if contentSize > 0 && contentBytes != nil {
		src := getByteByAddr(contentBytes, contentSize)
		buf := make([]byte, len(src))
		copy(buf, src)
		node.Content = buf
	}
	if err := client.DangerousInternals().SendNode(context.Background(), node); err != nil {
		return C.CString("ERR: " + err.Error())
	}
	return nil
}
