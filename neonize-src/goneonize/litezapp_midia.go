package main

// LiteZapp — transferência de mídia por arquivo (streaming), com progresso e cancelamento.
//
// Upload e Download originais trabalham com o arquivo inteiro em memória (ruim para documentos de até 2 GB em
// PCs de 4 GB). Aqui o arquivo é lido/gravado em disco aos pedaços (UploadReader / DownloadToFile do
// whatsmeow), e cada transferência tem uma "tag": TransferProgress(tag) diz quantos bytes já passaram pela
// rede e CancelTransfer(tag) interrompe na hora (o contexto é cancelado e o arquivo parcial é apagado).

/*
   #include <stdlib.h>
   #include <stdbool.h>
   #include <stdint.h>
   #include "header/cstruct.h"
*/
import "C"

import (
	"context"
	"fmt"
	"io"
	"os"
	"sync"
	"sync/atomic"

	"github.com/krypton-byte/neonize/defproto"
	"github.com/krypton-byte/neonize/utils"
	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"google.golang.org/protobuf/proto"
)

type transferencia struct {
	bytes  atomic.Int64
	cancel context.CancelFunc
}

var transferencias sync.Map // tag -> *transferencia

func iniciarTransferencia(tag string) (context.Context, *transferencia) {
	ctx, cancel := context.WithCancel(context.Background())
	t := &transferencia{cancel: cancel}
	if tag != "" {
		transferencias.Store(tag, t)
	}
	return ctx, t
}

func encerrarTransferencia(tag string, t *transferencia) {
	t.cancel()
	if tag != "" {
		transferencias.CompareAndDelete(tag, t)
	}
}

//export TransferProgress
func TransferProgress(tag *C.char) C.longlong {
	if v, ok := transferencias.Load(C.GoString(tag)); ok {
		return C.longlong(v.(*transferencia).bytes.Load())
	}
	return -1
}

//export CancelTransfer
func CancelTransfer(tag *C.char) {
	if v, ok := transferencias.Load(C.GoString(tag)); ok {
		v.(*transferencia).cancel()
	}
}

// arquivoTempContado conta o que a rede lê do arquivo cifrado. Antes disso o arquivo é cifrado (escrita) e,
// no vídeo, relido para montar o sidecar: essas passagens não contam.
type arquivoTempContado struct {
	*os.File
	t        *transferencia
	voltas   int // quantas vezes voltou ao início
	voltaEnv int // a partir de qual volta a leitura é o envio (vídeo: 2, depois do sidecar)
}

func (a *arquivoTempContado) Read(p []byte) (int, error) {
	n, err := a.File.Read(p)
	if a.voltas >= a.voltaEnv {
		a.t.bytes.Add(int64(n))
	}
	return n, err
}

func (a *arquivoTempContado) Write(p []byte) (int, error) { return a.File.Write(p) }

func (a *arquivoTempContado) Seek(off int64, whence int) (int64, error) {
	if off == 0 && whence == io.SeekStart {
		a.voltas++
		a.t.bytes.Store(0)
	}
	return a.File.Seek(off, whence)
}

//export UploadFile
func UploadFile(id *C.char, path *C.char, mediatype C.int, tag *C.char) *C.struct_BytesReturn {
	ret := defproto.UploadReturnFunction{}
	client := getClient(id)
	if client == nil {
		ret.Error = proto.String("client not found for the given uuid")
		return ProtoReturnV3(&ret)
	}
	tg := C.GoString(tag)
	ctx, t := iniciarTransferencia(tg)
	defer encerrarTransferencia(tg, t)
	f, err := os.Open(C.GoString(path))
	if err != nil {
		ret.Error = proto.String(err.Error())
		return ProtoReturnV3(&ret)
	}
	defer f.Close()
	tmp, err := os.CreateTemp("", "litezapp-up-*")
	if err != nil {
		ret.Error = proto.String(err.Error())
		return ProtoReturnV3(&ret)
	}
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmp.Name())
	}()
	tipo := utils.MediaType[int(mediatype)]
	volta := 1
	if tipo == whatsmeow.MediaVideo {
		volta = 2
	}
	resp, err := client.UploadReader(ctx, f, &arquivoTempContado{File: tmp, t: t, voltaEnv: volta}, tipo)
	if err != nil {
		ret.Error = proto.String(err.Error())
		return ProtoReturnV3(&ret)
	}
	ret.UploadResponse = utils.EncodeUploadResponse(resp)
	return ProtoReturnV3(&ret)
}

// arquivoBaixando conta os bytes que chegam da rede (Write sequencial). Truncate(0) é uma nova tentativa
// (zera); outro Truncate tira o MAC do fim: a parte de rede acabou, o resto (validar e decifrar) não conta.
type arquivoBaixando struct {
	*os.File
	t      *transferencia
	decifr atomic.Bool
}

func (a *arquivoBaixando) Write(p []byte) (int, error) {
	n, err := a.File.Write(p)
	if !a.decifr.Load() {
		a.t.bytes.Add(int64(n))
	}
	return n, err
}

func (a *arquivoBaixando) Truncate(size int64) error {
	if size == 0 {
		a.t.bytes.Store(0)
	} else {
		a.decifr.Store(true)
	}
	return a.File.Truncate(size)
}

// DownloadToPath downloads the media of a message to a file.
//
//export DownloadToPath
func DownloadToPath(id *C.char, messageProto *C.uchar, size C.int, path *C.char, tag *C.char) *C.char {
	return downloadLz(id, messageProto, size, path, tag, nil)
}

// DownloadToPathOrPhone also asks the phone for the file when the server no longer has it. It may take 40 s more.
//
//export DownloadToPathOrPhone
func DownloadToPathOrPhone(id *C.char, messageProto *C.uchar, size C.int, path *C.char, tag *C.char, chat *C.char, sender *C.char, messageID *C.char, fromMe C.bool) *C.char {
	return downloadLz(id, messageProto, size, path, tag,
		mediaInfoLz(C.GoString(chat), C.GoString(sender), C.GoString(messageID), bool(fromMe), ownJIDLz(id)))
}

func downloadLz(id *C.char, messageProto *C.uchar, size C.int, path *C.char, tag *C.char, info *types.MessageInfo) *C.char {
	client := getClient(id)
	if client == nil {
		return C.CString("client not found for the given uuid")
	}
	var message waE2E.Message
	if err := proto.Unmarshal(getByteByAddr(messageProto, size), &message); err != nil {
		return C.CString(err.Error())
	}
	var baixavel whatsmeow.DownloadableMessage
	switch {
	case message.ImageMessage != nil:
		baixavel = message.ImageMessage
	case message.VideoMessage != nil:
		baixavel = message.VideoMessage
	case message.AudioMessage != nil:
		baixavel = message.AudioMessage
	case message.DocumentMessage != nil:
		baixavel = message.DocumentMessage
	case message.StickerMessage != nil:
		baixavel = message.StickerMessage
	case message.DocumentWithCaptionMessage.GetMessage().GetDocumentMessage() != nil:
		baixavel = message.DocumentWithCaptionMessage.GetMessage().GetDocumentMessage()
	default:
		return C.CString("mensagem sem mídia para baixar")
	}
	tg := C.GoString(tag)
	ctx, t := iniciarTransferencia(tg)
	defer encerrarTransferencia(tg, t)
	saida := C.GoString(path)
	f, err := os.Create(saida)
	if err != nil {
		return C.CString(err.Error())
	}
	err = client.DownloadToFile(ctx, baixavel, &arquivoBaixando{File: f, t: t})
	if info != nil && mediaExpiredLz(err) {
		newPath, askErr := askPhoneForMediaLz(ctx, client, info, baixavel.GetMediaKey())
		if askErr == nil {
			setMediaPathLz(baixavel, newPath)
			if _, askErr = f.Seek(0, io.SeekStart); askErr == nil {
				askErr = f.Truncate(0)
			}
		}
		if askErr == nil {
			err = client.DownloadToFile(ctx, baixavel, &arquivoBaixando{File: f, t: t})
		} else if ctx.Err() != nil {
			err = ctx.Err()
		} else {
			err = fmt.Errorf("%w; %v", err, askErr)
		}
	}
	closeErr := f.Close()
	if err == nil {
		err = closeErr
	}
	if err != nil {
		_ = os.Remove(saida)
		return C.CString(err.Error())
	}
	return nil
}
