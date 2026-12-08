import { ArgumentsHost, ConflictException, InternalServerErrorException } from '@nestjs/common';
import { SafeExceptionFilter } from './http-observability';

function filtered(error: unknown) {
  const json = jest.fn();
  const res = {status: jest.fn().mockReturnValue({json})};
  const req = {requestId: 'test-request'};
  const host = {switchToHttp: () => ({getRequest: () => req, getResponse: () => res})};
  new SafeExceptionFilter().catch(error, host as unknown as ArgumentsHost);
  return json.mock.calls[0][0];
}

describe('draft conflict response codes', () => {
  it.each(['DRAFT_IN_USE', 'DRAFT_LEASE_REQUIRED'])('preserves %s for the existing web client', code => {
    expect(filtered(new ConflictException({code, message: 'Черновик недоступен'})))
      .toEqual({statusCode: 409, code, message: 'Черновик недоступен', requestId: 'test-request'});
  });
  it('does not expose arbitrary exception payloads or codes', () => {
    expect(filtered(new ConflictException({code: 'PRIVATE_INTERNAL_CODE', message: 'Конфликт', secret: 'private'})))
      .toEqual({statusCode: 409, message: 'Конфликт', requestId: 'test-request'});
    expect(filtered(new InternalServerErrorException({code: 'DRAFT_IN_USE', message: 'private'})).code).toBeUndefined();
  });
});
import {describe, it, expect, jest} from '@jest/globals';
