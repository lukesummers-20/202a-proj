module sorting_engine #(
    parameter N     = 8,                  // number of elements (>= 2)
    parameter WIDTH = 8                   // bits per element (>= 1)
) (
    input  logic               clk,       // clock
    input  logic               rst,       // asynchronous reset, active high
    input  logic               start,     // start request
    input  logic [N*WIDTH-1:0] in_data,   // unsorted array, element i at [i*WIDTH +: WIDTH]
    output logic               done,      // one-cycle pulse when out_data is updated
    output logic [N*WIDTH-1:0] out_data   // sorted array, element i at [i*WIDTH +: WIDTH]
);

    localparam int TOTAL = N * (N - 1);
    localparam int CW    = $clog2(N * N + 2) + 1;
    localparam int PW    = $clog2(N) + 1;

    typedef enum logic [1:0] {
        ST_IDLE = 2'd0,
        ST_SORT = 2'd1,
        ST_DONE = 2'd2
    } state_t;

    state_t             state;
    logic [N*WIDTH-1:0] work;
    logic [N*WIDTH-1:0] next_work;
    logic [CW-1:0]      cnt;
    logic [PW-1:0]      pos;

    // Combinational compare-and-swap at position pos
    always_comb begin
        next_work = work;
        for (int i = 0; i < N - 1; i++) begin
            if (pos == i[PW-1:0] &&
                work[i*WIDTH +: WIDTH] > work[(i+1)*WIDTH +: WIDTH]) begin
                next_work[i*WIDTH +: WIDTH]     = work[(i+1)*WIDTH +: WIDTH];
                next_work[(i+1)*WIDTH +: WIDTH] = work[i*WIDTH +: WIDTH];
            end
        end
    end

    // Control and working storage
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= ST_IDLE;
            done  <= 1'b0;
            cnt   <= '0;
            pos   <= '0;
        end else begin
            case (state)
                ST_IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        work  <= in_data;
                        cnt   <= '0;
                        pos   <= '0;
                        state <= ST_SORT;
                    end
                end

                ST_SORT: begin
                    if (cnt == CW'(TOTAL)) begin
                        done  <= 1'b1;
                        state <= ST_DONE;
                    end else begin
                        work <= next_work;
                        cnt  <= cnt + 1'b1;
                        if (pos == PW'(N - 2))
                            pos <= '0;
                        else
                            pos <= pos + 1'b1;
                    end
                end

                ST_DONE: begin
                    done <= 1'b0;
                    if (start) begin
                        work  <= in_data;
                        cnt   <= '0;
                        pos   <= '0;
                        state <= ST_SORT;
                    end else begin
                        state <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

    // Output register: updated only when a sort completes
    always_ff @(posedge clk) begin
        if (!rst && state == ST_SORT && cnt == CW'(TOTAL))
            out_data <= work;
    end

endmodule
