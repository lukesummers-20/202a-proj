module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        ST_IDLE    = 3'd0,
        ST_ADDR    = 3'd1,
        ST_ACKOUT  = 3'd2,
        ST_ACKWAIT = 3'd3,
        ST_WPTR    = 3'd4,
        ST_RD      = 3'd5,
        ST_RACK    = 3'd6
    } state_t;

    state_t    state;

    // Input synchronizers
    logic      scl_s1, scl_s2;
    logic      sda_s1, sda_s2;

    // Glitch-filtered signals
    logic      sclf, sdaf;
    logic      sclf_d, sdaf_d;
    logic [2:0] cnt_scl, cnt_sda;

    // Event strobes
    logic      sclr, sclf_fall, start_ev, stop_ev;

    // Protocol state
    logic [3:0] bitcnt;
    logic [7:0] sh;
    logic [7:0] ptr;
    logic       rd_q;
    logic       first_q;

    // Registers
    logic [7:0] r0, r1, r2, r3;

    logic [7:0] rdval;

    // Edge events (combinational)
    always_comb begin
        sclr      = sclf & ~sclf_d;
        sclf_fall = ~sclf & sclf_d;
        start_ev  = sdaf_d & ~sdaf & sclf;
        stop_ev   = ~sdaf_d & sdaf & sclf;
    end

    // Read data mux
    always_comb begin
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sclf    <= 1'b1;
            sdaf    <= 1'b1;
            sclf_d  <= 1'b1;
            sdaf_d  <= 1'b1;
            cnt_scl <= 3'd0;
            cnt_sda <= 3'd0;
            state   <= ST_IDLE;
            sda_o   <= 1'b1;
            bitcnt  <= 4'd0;
            sh      <= 8'd0;
            ptr     <= 8'd0;
            rd_q    <= 1'b0;
            first_q <= 1'b0;
            r0      <= 8'd0;
            r1      <= 8'd0;
            r2      <= 8'd0;
            r3      <= 8'd0;
        end else begin
            // Synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // Glitch filters: a change must persist for 5 consecutive samples
            if (scl_s2 != sclf) begin
                if (cnt_scl == 3'd4) begin
                    sclf    <= scl_s2;
                    cnt_scl <= 3'd0;
                end else begin
                    cnt_scl <= cnt_scl + 3'd1;
                end
            end else begin
                cnt_scl <= 3'd0;
            end

            if (sda_s2 != sdaf) begin
                if (cnt_sda == 3'd4) begin
                    sdaf    <= sda_s2;
                    cnt_sda <= 3'd0;
                end else begin
                    cnt_sda <= cnt_sda + 3'd1;
                end
            end else begin
                cnt_sda <= 3'd0;
            end

            sclf_d <= sclf;
            sdaf_d <= sdaf;

            // Protocol engine
            if (start_ev) begin
                state  <= ST_ADDR;
                bitcnt <= 4'd0;
                sh     <= 8'd0;
                sda_o  <= 1'b1;
            end else if (stop_ev) begin
                state  <= ST_IDLE;
                sda_o  <= 1'b1;
            end else begin
                case (state)
                    ST_IDLE: begin
                        // ignore everything until next START
                    end

                    ST_ADDR: begin
                        if (sclf_fall) sda_o <= 1'b1;
                        if (sclr) begin
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                if (sh[6:0] == 7'h3C) begin
                                    rd_q    <= sdaf;
                                    first_q <= 1'b1;
                                    state   <= ST_ACKOUT;
                                end else begin
                                    state   <= ST_IDLE;
                                end
                            end else begin
                                sh     <= {sh[6:0], sdaf};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    ST_ACKOUT: begin
                        if (sclf_fall) begin
                            sda_o <= 1'b0;
                            state <= ST_ACKWAIT;
                        end
                    end

                    ST_ACKWAIT: begin
                        if (sclr) begin
                            bitcnt <= 4'd0;
                            if (rd_q) begin
                                sh    <= rdval;
                                ptr   <= ptr + 8'd1;
                                state <= ST_RD;
                            end else begin
                                state <= ST_WPTR;
                            end
                        end
                    end

                    ST_WPTR: begin
                        if (sclf_fall) sda_o <= 1'b1;
                        if (sclr) begin
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                state  <= ST_ACKOUT;
                                if (first_q) begin
                                    ptr     <= {sh[6:0], sdaf};
                                    first_q <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: r0 <= {sh[6:0], sdaf};
                                        8'd1: r1 <= {sh[6:0], sdaf};
                                        8'd2: r2 <= {sh[6:0], sdaf};
                                        8'd3: r3 <= {sh[6:0], sdaf};
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                            end else begin
                                sh     <= {sh[6:0], sdaf};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    ST_RD: begin
                        if (sclf_fall) begin
                            if (bitcnt < 4'd8) begin
                                sda_o  <= sh[7];
                                sh     <= {sh[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= ST_RACK;
                            end
                        end
                    end

                    ST_RACK: begin
                        if (sclr) begin
                            if (sdaf == 1'b0) begin
                                sh     <= rdval;
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd0;
                                state  <= ST_RD;
                            end else begin
                                state  <= ST_IDLE;
                            end
                        end
                    end

                    default: state <= ST_IDLE;
                endcase
            end
        end
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
