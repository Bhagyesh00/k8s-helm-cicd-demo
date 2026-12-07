package io.github.bhagyesh00.hello;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class HelloController {

	private final String greeting;
	private final String version;

	public HelloController(@Value("${app.greeting}") String greeting,
			@Value("${app.version}") String version) {
		this.greeting = greeting;
		this.version = version;
	}

	@GetMapping("/hello")
	public Hello hello() {
		return new Hello(greeting, version);
	}

	public record Hello(String greeting, String version) {
	}

}
