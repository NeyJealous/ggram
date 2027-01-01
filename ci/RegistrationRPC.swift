// Compiled in TelegramCore. Return the actual TL answer, including boolFalse.
// Keep existing engine methods for the other clients of TelegramCore.
public func ggPersonalNotificationRPC(account: Account, token: Data, voip: Bool, register: Bool, encrypted: Bool, sandbox: Bool, otherAccountUserIds: [PeerId.Id], excludeMutedChats: Bool) -> Signal<(Bool?, Int32, String), NoError> {
    let type: Int32 = voip ? 9 : 1
    let ids = otherAccountUserIds.map { $0._internalGetInt64Value() }
    let raw = hexString(token)

    func execute(_ secret: Data) -> Signal<(Bool?, Int32, String), NoError> {
        let request = register
            ? Api.functions.account.registerDevice(flags: excludeMutedChats ? 1 : 0, tokenType: type, token: raw, appSandbox: sandbox ? .boolTrue : .boolFalse, secret: Buffer(data: secret), otherUids: ids)
            : Api.functions.account.unregisterDevice(tokenType: type, token: raw, otherUids: ids)
        return account.network.request(request, automaticFloodWait: false, failOnServerErrors: true)
        |> map { response -> (Bool?, Int32, String) in
            if case .boolTrue = response { return (true, 0, "") }
            return (false, 0, "")
        }
        |> `catch` { error -> Signal<(Bool?, Int32, String), NoError> in
            return .single((nil, Int32(error.errorCode), error.errorDescription ?? "RPC"))
        }
    }

    if register && encrypted {
        return masterNotificationsKey(account: account, ignoreDisabled: false)
        |> take(1)
        |> mapToSignal { execute($0.data) }
    }
    return execute(Data())
}
