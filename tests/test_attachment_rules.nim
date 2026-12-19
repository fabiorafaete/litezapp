## Attachment rules: category, MIME, send kind and size text.
import std/unittest
import attachment_rules, config

suite "attachment rules":
  test "only native formats become media; the rest goes as a document":
    check categoryOf("C:\\a\\photo.JPG") == CATEGORY_IMAGE
    check categoryOf("clip.mp4") == CATEGORY_VIDEO
    check categoryOf("song.mp3") == CATEGORY_AUDIO
    check categoryOf("movie.mkv") == CATEGORY_DOCUMENT
    check categoryOf("no_extension") == CATEGORY_DOCUMENT

  test "media sent as a document gets a generic MIME":
    check mimeForSending("photo.png", CATEGORY_IMAGE) == "image/png"
    check mimeForSending("photo.png", CATEGORY_DOCUMENT) == "application/octet-stream"
    check mimeForSending("file.pdf", CATEGORY_DOCUMENT) == "application/pdf"

  test "media over its limit is sent as a document":
    check uploadKind(CATEGORY_IMAGE, MAX_IMAGE_BYTES) == 0
    check uploadKind(CATEGORY_IMAGE, MAX_IMAGE_BYTES + 1) == 3
    check uploadKind(CATEGORY_VIDEO, MAX_MEDIA_BYTES) == 1
    check uploadKind(CATEGORY_VIDEO, MAX_MEDIA_BYTES + 1) == 3
    check uploadKind(CATEGORY_AUDIO, 10) == 2
    check uploadKind(CATEGORY_DOCUMENT, 10) == 3

  test "size text follows the interface language":
    let before = idiomaUi
    defer: idiomaUi = before
    idiomaUi = idPt.ord
    check formatFileSize(512) == "512 bytes"
    check formatFileSize(2048) == "2 KB"
    check formatFileSize(2_516_582) == "2,4 MB"
    check formatFileSize(1_610_612_736) == "1,5 GB"
    check categoryLabel(CATEGORY_IMAGE) == "Imagem"
    idiomaUi = idEn.ord
    check formatFileSize(2_516_582) == "2.4 MB"
    check categoryLabel(CATEGORY_IMAGE) == "Image"
