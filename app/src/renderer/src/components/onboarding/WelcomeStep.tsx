import { GmacWordmark } from '../GmacWordmark'
import { ArrowRightIcon } from '../icons/ArrowRightIcon'

interface WelcomeStepProps {
  onStart?: () => void
}

export function WelcomeStep({ onStart }: WelcomeStepProps) {
  return (
    <main className="relative z-10 flex flex-1 flex-col items-center justify-center px-6 pb-10">
      <div className="animate-fade-up">
        <h1
          aria-label="Welcome to Gmac"
          className="gm-display flex items-baseline justify-center gap-3 text-[44px] leading-none text-[var(--ink)]"
        >
          <span>Welcome to</span>
          <GmacWordmark className="h-[46px] w-auto translate-y-[5px]" />
        </h1>
      </div>

      <div className="mt-9 animate-fade-up-delayed">
        <button
          type="button"
          onClick={onStart}
          className="app-no-drag gm-btn-primary group rounded-full px-7 py-3 text-[15px]"
        >
          <span>Start</span>
          <ArrowRightIcon className="h-4 w-4 transition-transform duration-200 group-hover:translate-x-0.5" />
        </button>
      </div>
    </main>
  )
}
