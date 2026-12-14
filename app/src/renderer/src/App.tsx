import { Suspense, lazy, useEffect, useState } from 'react'
import { AppScreen } from '../../shared/ipc'
import { Home } from './components/home/Home'

const Onboarding = lazy(() =>
  import('./components/onboarding/Onboarding').then((m) => ({ default: m.Onboarding }))
)

function resolveInitialScreen(): AppScreen {
  const screenParam = new URLSearchParams(window.location.search).get('screen')
  return screenParam === 'home' ? 'home' : 'onboarding'
}

export default function App() {
  const [screen, setScreen] = useState<AppScreen>(resolveInitialScreen)

  useEffect(() => {
    const syncActivity = (active: boolean) => {
      document.documentElement.classList.toggle('window-inactive', !active)
    }

    const handleVisibility = () => {
      syncActivity(!document.hidden && document.hasFocus())
    }
    const handleFocus = () => syncActivity(!document.hidden)
    const handleBlur = () => syncActivity(false)

    syncActivity(!document.hidden && document.hasFocus())
    window.addEventListener('focus', handleFocus)
    window.addEventListener('blur', handleBlur)
    document.addEventListener('visibilitychange', handleVisibility)
    const unsubscribeActivity = window.gmac?.onWindowActivity?.((active) => {
      syncActivity(active && !document.hidden)
    })

    return () => {
      window.removeEventListener('focus', handleFocus)
      window.removeEventListener('blur', handleBlur)
      document.removeEventListener('visibilitychange', handleVisibility)
      unsubscribeActivity?.()
    }
  }, [])

  const handleOnboardingComplete = () => {
    setScreen('home')
  }

  const handleOpenOnboarding = () => {
    setScreen('onboarding')
  }

  return (
    <div className="relative h-screen w-full overflow-hidden bg-[var(--g-page)]">
      {screen === 'home' ? (
        <div className="h-full w-full">
          <Home onOpenOnboarding={handleOpenOnboarding} />
        </div>
      ) : (
        <div className="h-full w-full">
          <Suspense fallback={null}>
            <Onboarding onComplete={handleOnboardingComplete} />
          </Suspense>
        </div>
      )}
    </div>
  )
}
