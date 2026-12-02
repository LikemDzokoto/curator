import * as React from "react"
import { cn } from "@/lib/utils"

function Input({ className, type, ...props }: React.ComponentProps<"input">) {
  return (
    <input
      type={type}
      data-slot="input"
      className={cn(
        "h-9 w-full min-w-0 rounded-md bg-ink-3 px-3 py-1 text-base transition-[background-color,box-shadow] duration-150 focus:bg-ink-4 max-md:h-11 outline-none selection:bg-primary selection:text-primary-foreground file:inline-flex file:h-7 file:border-0 file:bg-transparent file:text-sm file:font-medium file:text-foreground placeholder:text-muted-foreground disabled:pointer-events-none disabled:cursor-not-allowed disabled:opacity-50 md:text-sm dark:bg-input/30",
        "focus-visible:outline-2 focus-visible:outline-ring",
        "aria-invalid:shadow-[0_0_0_1px_var(--negative)]",
        className
      )}
      {...props}
    />
  )
}

export { Input }
