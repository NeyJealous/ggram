self.registeredNotificationTokensDisposable.set((combineLatest(
            queue: .mainQueue(),
            settings,
            self.activeAccountContexts
        )
        |> deliverOnMainQueue).start(next: { settings, activeAccountsAndInfo in
            let (primary, activeAccounts, _) = activeAccountsAndInfo
            var targets: [GGPushDriver.Endpoint] = []
            for (_, context, _) in activeAccounts {
                let current = context.account
                let enabled = settings.allAccounts || current === primary?.account
                let peers = activeAccounts.map { $0.1.account }.filter {
                    $0.testingEnvironment == current.testingEnvironment && $0.peerId.id != current.peerId.id
                }
                let activeIds = peers.filter { settings.allAccounts || $0 === primary?.account }.map { $0.peerId.id }
                let allIds = peers.map { $0.peerId.id }
                let endpoint = GGPushDriver.Endpoint(account: current, enabled: enabled, testing: current.testingEnvironment) { token, voip, register, encrypted, reply in
                    let signal = ggPersonalNotificationRPC(account: current, token: token, voip: voip, register: register, encrypted: encrypted, sandbox: sandbox, otherAccountUserIds: register ? activeIds : allIds, excludeMutedChats: !settings.includeMuted)
                    let disposable = (signal |> deliverOnMainQueue).start(next: { value in
                        reply(value.0, value.1, value.2)
                    })
                    return { disposable.dispose() }
                }
                targets.append(endpoint)
            }
            GGPushDriver.shared.update(targets)
        }))
    }
