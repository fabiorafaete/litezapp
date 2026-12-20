## The answer of the DLL with everyone in the groups of a community.
import std/unittest
import ../src/core/[pb_groups, pb_jid, pb_wire, protobuf_mini]

suite "community members":
  test "every member of the answer is read":
    var list = ""
    for user in ["111", "222"]: addMsgField(list, 1, codificarJid(PbJid(user: user, server: "lid")))
    var answer = ""
    addMsgField(answer, 4, list)
    let r = decodeCommunityMembers(answer)
    check r.error == "" and r.members.len == 2
    check r.members[0].user == "111" and r.members[1].user == "222"

  test "an error brings no members":
    var answer = ""
    addMsgField(answer, 1, "not allowed")
    let r = decodeCommunityMembers(answer)
    check r.error == "not allowed" and r.members.len == 0
    check decodeCommunityMembers("").members.len == 0
