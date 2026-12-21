import { isolatedReviewerProjection } from './reviewer-projection';

const demo = 'postgresql://ersi_assessment_reader:fixture@127.0.0.1:5439/ersi_assessment_demo';

describe('isolated reviewer database configuration', () => {
  it.each([
    ['external host', demo.replace('127.0.0.1', 'db.example.invalid')],
    ['other database', demo.replace('/ersi_assessment_demo', '/reestr')],
    ['application role', demo.replace('ersi_assessment_reader', 'app')],
    ['missing port', demo.replace(':5439', '')],
    ['missing password', demo.replace(':fixture', '')],
    ['unexpected settings', demo + '?connection_limit=20'],
  ])('rejects %s before constructing a database client', (_, target) => {
    expect(() => isolatedReviewerProjection(target)).toThrow('Expected dedicated loopback assessment database');
  });
});
